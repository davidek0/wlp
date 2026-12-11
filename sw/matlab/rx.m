%% D.E.
function [zs, rxState] = rx(ys, debug, M, sps, beta, span, fs, pilotFreq, nBarkerRep)
    arguments
        ys;
        debug = false;                                     % true -> console logs + graphs
        M = 16;
        sps  = 10;        %changed                                  % must match tx
        beta = 0.50;      %changed                                 % RRC rolloff, must match tx
        span = 8;                                          % RRC span in symbols, must match tx
        % fs   = 10e6;                                       % host sample rate (Hz); sets the Hz scale of freqOffset
        fs = 5e6;
        pilotFreq = 2e6;    % Hz - tx pilot tone (must match tx); 0 = off, use Barker coarse
        nBarkerRep = 2;    % Barker-13 repeats (EVEN); must match tx's preamble
    end

    %% Preamble + matched-filter construction (mirrors tx's rccUpsample)
    % Barker-13 x nBarkerRep chips, shaped by the same RRC pulse the payload
    % rides on, so the sync correlator sees the preamble as actually
    % transmitted. p1/p2 are the two shaped halves (sync combines them
    % noncoherently).
    barkerCode = comm.BarkerCode(Length=13, SamplesPerFrame=13*nBarkerRep);
    [b, p, h, p1, p2] = preamble(barkerCode, sps, beta, span); % Note: b is unchanged in preamble fnc (just sent back to us).
    nP = numel(b);
    k  = log2(M);

    ys = ys(:);
    % Remove DC before anything else: LO leakage / ADC offset lands at 0 Hz at
    % baseband and rides in EVERY sync window, inflating the energy that the
    % normalized sync score divides by (measured: a DC tone ~9 dB above the
    % signal crushes the score from ~0.97 to ~0.35 - looks like "no preamble").
    % It would also bias the preamble gain estimate toward DC.
    ys = ys - mean(ys);
    % [bhp, ahp] = butter(2, 2*1000/fs, 'high'); 
    % ys = filtfilt(bhp, ahp, ys);

    %% 0) Pilot pre-derotation (MAIN path): hunt the tone and remove the coarse
    %%    CFO BEFORE the matched filter. Order matters: the RRC matched filter
    %%    is narrowband (+-375 kHz), so a large CFO (e.g. 1.5 MHz at fs=5 MHz)
    %%    shifts the whole signal into the filter stopband and z ~ 0 - the
    %%    frame is unrecoverable after the MF. Derotating first also makes
    %%    frameSync CFO-immune (the noncoherent Barker sync alone only tolerates
    %%    |CFO| < fs/(13*nBarkerRep*sps) ~ 19 kHz at sps=10, nBarkerRep=2). The pilot hunt is
    %%    unambiguous up to |CFO| < fs/2 = 2.5 MHz at fs = 5 MHz.
    fPilot = 0;
    if pilotFreq ~= 0
        fPilot = cfoPilot(ys, pilotFreq, fs);
        ys = derotatePerSample(ys, fPilot, fs);
        if debug
            fprintf('rx pilot: %+.1f Hz - derotated before sync/MF\n', fPilot);
        end
    end

    %% 1) Frame sync at sample rate: normalized, CFO-tolerant preamble match.
    %    score(i) correlates the two Barker-13 halves of the window against
    %    their own shaped templates, adds the magnitudes (noncoherent), and
    %    divides by the window energy - so it is the fraction of preamble
    %    energy that matched, gain-invariant, unlike the old absolute
    %    0.5*sum(|p|^2) threshold that silently assumed a unity channel
    %    (cable-only). Noncoherent halves also survive a TX/RX LO offset up
    %    to ~1/(2*half length) (~48 kHz at fs=10 MHz, sps=8); a coherent
    %    26-chip match collapses above ~24 kHz. NO argmax fallback: if no
    %    window clears tau, there is no preamble worth decoding - NO SYNC is
    %    a real outcome and the best score reports how far off the link is.
    Lp = numel(p);
    tau = 0.64;   % calibrated on the real frame: worst false (payload-only
                  % capture, any SNR) 0.594; true preamble >= 0.669 even at
                  % 44 kHz CFO; pure noise 0.25. Above ~48 kHz CFO the coarse
                  % CFO estimate wraps (half-spacing ambiguity) anyway.
    if numel(ys) < Lp
        if debug
            fprintf('rx sync: frame too short (%d < %d samples), no sync\n', numel(ys), Lp);
        end
        zs = [];
        rxState = struct('frameFound', false, 'syncScore', 0, 'syncScoreAt', 0, ...
            'syncThresh', tau, 'decoded', []);
        return;
    end
    [i0, score, hit, syn] = frameSync(ys, p, p1, p2, tau);
    if debug && hit
        fprintf('rx sync: i0=%d, score=%.3f (thresh=%.2f)\n', i0, score(i0), tau);
    end
    if ~hit
        if debug
            fprintf('rx sync: NO SYNC - best score=%.3f @ sample %d (need %.2f)\n', ...
                syn.best, syn.bestAt, tau);
        end
        zs = [];
        rxState = struct('frameFound', false, 'syncScore', syn.best, ...
            'syncScoreAt', syn.bestAt, 'syncThresh', tau, 'decoded', []);
        return;
    end

    % %% 2) RRC matched filter -> raised-cosine, ISI-free at symbol centers.
    % z = matchedFilter(ys, h);

    % %% 3) Coarse CFO, integer Hz: the two identical 13-chip Barker halves of the
    % %    preamble give an estimate unambiguous for |f| < fs/(2*13*sps) (~48 kHz
    % %    at fs=10 MHz, sps=8) but noisy (~hundreds of Hz at 20 dB). Refine on an
    % %    integer-Hz grid around it, scored by EVM of the first payload symbols,
    % %    then per-sample derotate the whole frame.
    % off = i0 + span*sps + nP*sps;                           % first payload symbol in z
    %% 2) RRC matched filter -> raised-cosine, ISI-free at symbol centers.
    z = matchedFilter(ys, h);
    off = i0 + span*sps + nP*sps;                           % first payload symbol in z

    %% 2b) NEW: Gardner timing loop. Rotation-invariant TED, so it runs BEFORE
    %%     CFO correction. Estimates the per-symbol timing trajectory once;
    %%     every decimation below reads z at the tracked positions.
    [muf, nSym] = gardnerTrack(z, off, sps, nP);
    if debug
        fprintf('rx timing: mu0=%+.2f, muEnd=%+.2f samples\n', muf(1), muf(end));
    end

    %% 3) Coarse CFO residual refinement. The pilot estimate was already applied
    %%    to ys in step 0; the EVM grid polishes the residual (~1 FFT bin).
    %%    Fallback (no pilot): the Barker-halves estimate. Both via cfoCoarse.
    if pilotFreq ~= 0
        % ys was already derotated by the pilot estimate in step 0, so refine
        % the residual (pilot bin error, < fs/N ~ 2 kHz) around 0 on the EVM
        % grid; report the total offset.
        [fRes, z] = cfoCoarse(z, i0, b, off, sps, span, M, fs, muf, 0);
        fHz = fPilot + fRes;
    else
        % [fHz, z] = cfoCoarse(z, i0, b, off, sps, span, M, fs);
        [fHz, z] = cfoCoarse(z, i0, b, off, sps, span, M, fs, muf);   % + muf
    end

    if debug
        fprintf('rx cfo coarse: %+.1f Hz\n', fHz);
    end

    %% 4) First demod pass: blind gain -> decimate at symbol centers -> 16-QAM
    % [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M);
    [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M, muf);  % + muf (both call sites)

    if debug
        fprintf('rx payload: off=%d, nSym=%d\n', off, nSym);
    end

    %% 5) Fine CFO: decision-directed residual phase ramp over the payload.
    %    After the integer-Hz coarse stage the residual is small enough that
    %    payload decisions are reliable; the fit over thousands of symbols
    %    resolves sub-Hz (a 26-chip preamble alone cannot). Each residual is
    %    removed by a per-sample derotation, then re-demod. Remaining constant
    %    phase is absorbed by the gain estimate in demodPass.
    for it = 1:2
        nUse = min(4096 * 16^(it-1), nSym);                 % 4096, then all symbols
        df   = cfoFine(y, sym, M, sps, fs, nUse);
        fHz  = fHz + df;
        z    = derotatePerSample(z, df, fs);
        % [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M);
        [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M, muf);  % + muf (both call sites)

        if debug
            fprintf('rx cfo fine %d: %+.3f Hz (total %+.2f Hz)\n', it, df, fHz);
        end
    end

    %% 6) Symbols -> bit stream (mirror of bit2int + reshape in tx)
    bits = sym2bits(sym, k);

    %% 7) Hamming decode
    zs = decode(bits, 15, 11);
    if debug
        ref = qammod(sym, M, 'gray', InputType='integer', UnitAveragePower=true);
        evm = sqrt(mean(abs(y - ref).^2));                 % unit-average-power grid -> ref power = 1
        fprintf('rx demod: %d syms, EVM=%.2f%%, decoded %d bits\n', numel(sym), 100*evm, numel(zs));
    end

    %% State export: field names chosen so viz.m can dig them out
    rxState = struct( ...
        'rxSignal',  y, ...                % symbol-rate payload, equalized (viz finds 'y')
        'fs',        fs, ...               % host sample rate (Hz)
        'sps',       sps, ...
        'frameFound', true, ...
        'frameStart', i0, ...              % sample index of preamble start
        'syncScore',  score(i0), ...        % normalized preamble match at lock
        'syncThresh', tau, ...
        'freqOffset', fHz, ...             % total CFO estimate (coarse + fine), Hz at host rate
        'gainEstimate', g, ...             % complex channel estimate from preamble
        'symsRaw',   strobeAt(z, off + (0:nSym-1)'*sps + muf), ... % pre-equalization, tracked centers
        'symsEq',    y, ...
        'bits',      bits, ...             % Hamming-encoded bits (pre-decode)
        'decoded',   zs);

    %% Debug graphs (only when asked; the viz.m dashboard in main.m is untouched)
    %    Reuse one named figure per plot (find-or-create, like viz.m's getFig) -
    %    a bare figure('Name',...) would spawn a NEW figure every frame and
    %    bury the constellation under a stack of sync plots.
    if debug
        getNamedFig('rx frame sync');
        plot(score); hold on; grid on;
        yline(tau, 'r--', 'threshold');
        xline(i0, 'g', sprintf('i0=%d', i0));
        title('Normalized preamble match score'); xlabel('sample index'); ylabel('score');

        getNamedFig('rx timing');                    % <-- NEW
        plot(muf); grid on;                          % <-- NEW
        title('Gardner timing trajectory \mu(k)');    % <-- NEW
        xlabel('payload symbol'); ylabel('samples');% <-- NEW

        eqSig = z(off:end) / g;   % equalized, CFO-corrected payload waveform
        viz('constellation', rxState.symsEq, rxState.symsRaw, k);
        viz('evm',           rxState.symsEq, rxState.symsRaw, k);
        viz('eye',           eqSig, sps, 'RX equalized payload');
        viz('spectrum',      ys, eqSig, fs, 'capture', 'matched + equalized');
    end
end

%% Find-or-create a named figure and bring it to front (mirrors viz.m's getFig)

function fig = getNamedFig(name)
    fig = findobj('Type', 'figure', 'Name', name);
    if isempty(fig)
        fig = figure('Name', name, 'NumberTitle', 'off');
    else
        fig = fig(1);
        figure(fig);
        clf(fig);
    end
end

%% Preamble chips + RRC filters, mirroring tx's construction

function [b, p, h, p1, p2] = preamble(barkerCode, sps, beta, span)
    b = barkerCode();  b = b(:);                            % ±1 chips, symbol rate
    h = rcosdesign(beta, span, sps);  h = h(:);             % RRC pulse, same as tx
    % p = conv(upsample(b, sps), h) * sqrt(sps);  p = p(:);   % preamble as actually transmitted
    p = upfirdn(b, h, sps) * sqrt(sps); p = p(:);
    nRep = numel(b) / 2;                                    % the two 13-chip halves
    p1 = upfirdn(b(1:nRep),       h, sps) * sqrt(sps); p1 = p1(:);
    p2 = upfirdn(b(nRep+1:end),   h, sps) * sqrt(sps); p2 = p2(:);
end

%% Frame sync: normalized, CFO-tolerant preamble detection. Candidate windows
%  are scored by combining the two shaped Barker-13 halves noncoherently and
%  normalizing by the window energy:
%    score(i) = (|corr(ys(i:i+L1-1), p1)| + |corr(ys(i+nShift:i+Lp-1), p2)|)
%               / sqrt(sum|ys(i:i+Lp-1)|^2 * (|p1|^2 + |p2|^2))
%  The score is the fraction of preamble energy that matched, in [0,1],
%  independent of receive gain. The first threshold crossing is the RISING
%  EDGE of the peak (a frame starting mid-buffer crosses up to a preamble
%  length early), so after the first crossing take the PEAK of the first
%  cleared cluster. No argmax fallback - NO SYNC is returned instead, with
%  the best score and its position so the caller can see how far off it was.

function [i0, score, hit, syn] = frameSync(ys, p, p1, p2, tau)
    nShift = numel(p) - numel(p1);            % half spacing, 13*sps samples
    En     = sum(abs(p1).^2) + sum(abs(p2).^2);
    c1 = conv(ys, flip(conj(p1)), 'valid');   % half 1 in window ys(i : i+L1-1)
    c2 = conv(ys, flip(conj(p2)), 'valid');   % half 2 in window ys(i+nShift : i+numel(p)-1)
    cE = [0; cumsum(abs(ys).^2)];            % prefix sums of |ys|^2
    i  = (1:numel(ys) - numel(p) + 1)';      % candidate window starts
    S  = abs(c1(i)) + abs(c2(i + nShift));    % noncoherent combine of the halves
    score = S ./ sqrt((cE(i + numel(p)) - cE(i)) * En);
    [best, bestAt] = max(score);
    syn = struct('best', best, 'bestAt', bestAt);
    hit = find(score >= tau, 1);
    if isempty(hit)
        i0 = 0;  hit = false;  return;
    end
    last = min(hit + numel(p), numel(score));
    [~, pk] = max(score(hit:last));
    i0 = hit + pk - 1;
    hit = true;
end

%% RRC matched filter (full conv; symbol centers are read out later)

function z = matchedFilter(ys, h)
    z = conv(ys, flip(conj(h)));
end

%% Coarse CFO (integer Hz) + per-sample derotation. The preamble is two
%  identical halves (nRep chips each) nRep*sps samples apart, so the phase between
%  the two coherently correlated halves is 2*pi*f*nRep*sps (unambiguous for
%  |f| < 1/(2*nRep*sps) cycles/sample). That estimate is noisy (~hundreds of Hz
%  at 20 dB), so refine on an integer-Hz grid around it, scored by EVM of the
%  first nScore payload symbols, then derotate the whole frame per sample.

function [fHz, z] = cfoCoarse(z, i0, b, off, sps, span, M, fs, muf, f0in)    % +muf, optional f0in
    nRep   = numel(b) / 2;                                  % chips per half (13*nBarkerRep/2)
    pre    = z(i0 + span*sps + (0:2*nRep-1)*sps);           % MF'd preamble chips; Why (i0 + span*sps)(2*nrep-1)*sps
    if nargin >= 10 && ~isempty(f0in)
        f0 = round(f0in);                                  % seed from the pilot tone
    else
        c1     = b(1:nRep)'        * pre(1:nRep);               % half 1 vs b13
        c2     = b(nRep+1:2*nRep)' * pre(nRep+1:2*nRep);         % half 2 vs b13
        f0     = round(angle(c2 * conj(c1)) / (2*pi*nRep*sps) * fs);  % preamble estimate, Hz %TODO: understand...
    end
    % nScore = min(1024, floor((numel(z) - off + 1) / sps));  % symbols used for scoring
    nScore = min(1024, numel(muf));
    seg    = z(1 : off + nScore*sps);                       % prefix covering them
    bestEVM = inf;  fHz = f0;
    for fc = f0 + (-1500:15:1500)                           % integer-Hz grid around f0
        zs  = derotatePerSample(seg, fc, fs);
        g   = estimateGain(zs, i0, b, sps, span);
        % y   = decimateEqualize(zs, off, sps, g);  y = y(1:nScore);
        y   = decimateEqualize(zs, off, sps, g, muf(1:nScore));   % <- pass ONLY the scored prefix
        sy  = demodQAM(y, M);
        ref = qammod(sy, M, 'gray', InputType='integer', UnitAveragePower=true);
        evm = mean(abs(y - ref).^2);
        if evm < bestEVM
            bestEVM = evm;  fHz = fc;
        end
    end
    z = derotatePerSample(z, fHz, fs);
end

%% Pilot-tone coarse CFO (Hz). TX adds a tone at pilotFreq, outside the signal
%  band, so it is the tallest narrowband peak in the PSD of the capture. Just
%  take the max over BOTH frequency halves past a DC margin (the signal band
%  is +-375 kHz, LO leakage sits at DC) - a large CFO aliases the tone across
%  Nyquist (pilot 2 MHz + CFO 1.5 MHz = 3.5 MHz -> -1.5 MHz at fs = 5 MHz), so
%  a positive-half-only search misses it. Wrap the result into (-fs/2, fs/2]:
%  the estimate is then correct mod fs, i.e. unambiguous for |CFO| < fs/2
%  (2.5 MHz at fs = 5 MHz - a 1.5 MHz offset IS recoverable). Bin spacing is
%  fs/N (~2 kHz on a short frame); the EVM grid in cfoCoarse polishes it.

function fHz = cfoPilot(ys, pilotFreq, fs, margin)
    if nargin < 4, margin = 450e3; end   % ignore |f| < margin
    N   = numel(ys);
    Y   = fftshift(fft(ys));
    f   = ((0:N-1)' - floor(N/2)) * fs / N;      % bin frequencies after fftshift
    far = find(abs(f) > margin);                % both halves, past the margin
    [~, pk] = max(abs(Y(far)));
    fMeas  = f(far(pk));
    fHz    = round(mod(fMeas - pilotFreq + fs/2, fs) - fs/2);   % wrap to +-fs/2
end

%% Per-sample fine phase derotation: remove fHz via a ramp across the frame.

function z = derotatePerSample(z, fHz, fs)
    z = z .* exp(-1j*2*pi*(fHz/fs)*(0:numel(z)-1)');
end

%% Fine residual CFO (Hz): decision-directed linear fit of the residual phase
%  ramp over the first nUse payload symbols (rad/symbol -> Hz).

function df = cfoFine(y, sym, M, sps, fs, nUse)
    nUse = min(nUse, numel(y));
    ref = qammod(sym(1:nUse), M, 'gray', InputType='integer', UnitAveragePower=true);
    e   = unwrap(angle(y(1:nUse) .* conj(ref)));
    p   = polyfit((0:nUse-1)', e, 1);
    df  = p(1) * fs / (2*pi*sps);
end

%% NEW: Gardner timing loop, preamble-seeded. Tracks the fractional symbol-
%  timing offset mu(k) with a 2nd-order (PI) loop:
%    proportional path -> kills the fractional offset frame sync can't see
%    integrator          -> absorbs symbol-clock drift (SRO) over the frame
%  TED: e = Re{ conj(y(k-1/2)) * (y(k) - y(k-1)) }, rotation-invariant.
%  Raw e > 0 means we sampled LATE, hence the sign flip before the update.
%  Loop starts at the first preamble chip so it is partly converged when the
%  payload begins. muf is returned aligned to payload symbols.

function [muf, nSym] = gardnerTrack(z, off, sps, nPre)
    tStart = off - nPre*sps;                     % first preamble chip center in z
    nSym   = floor((numel(z) - off + 1) / sps);  % payload symbols (as before)
    nTot   = nPre + nSym;
    Kp = 0.05;  Ki = 1e-3;      % settle ~100 syms; slew limit Ki/2 ~ 50 ppm at sps=10
    mu = 0; integ = 0; yprev = 0;
    muAll = zeros(nTot, 1);
    for k = 1:nTot
        t     = tStart + (k-1)*sps + mu;
        yk    = strobeAt(z, t);
        yhalf = strobeAt(z, t - sps/2);
        muAll(k) = mu;                           % offset actually used at symbol k
        e = real(conj(yhalf) * (yk - yprev));    % Gardner TED
        e = e / (abs(yk)^2 + abs(yprev)^2 + 1e-12);   % gain-invariant
        e = max(min(e, 0.5), -0.5);              % clamp: one bad decision can't derail
        e = -e;                                  % e_raw > 0 = late -> decrease mu
        integ = integ + Ki*e;
        mu    = mu + Kp*e + integ;
        yprev = yk;
    end
    muf = muAll(nPre+1 : end);                   % align to payload symbols
end

%% NEW: Catmull-Rom cubic interpolation of z at fractional sample index t
%  (scalar or vector). t is 1-based, clamped to valid range.

function y = strobeAt(z, t)
    t  = t(:);
    n  = floor(t);  fr = t - n;
    n  = min(max(n, 2), numel(z) - 2);
    y  = z(n-1) .* (-0.5*fr + fr.^2 - 0.5*fr.^3) ...
       + z(n)   .* ( 1    - 2.5*fr.^2 + 1.5*fr.^3) ...
       + z(n+1) .* ( 0.5*fr + 2.0*fr.^2 - 1.5*fr.^3) ...
       + z(n+2) .* (-0.5*fr.^2 + 0.5*fr.^3);
end

%% One demod pass: blind gain from preamble -> decimate at symbol centers -> QAM

% function [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M)
%     g   = estimateGain(z, i0, b, sps, span);
%     [y, nSym] = decimateEqualize(z, off, sps, g);
%     sym = demodQAM(y, M);
% end
function [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M, muf)   % <- + muf
    g   = estimateGain(z, i0, b, sps, span);
    [y, nSym] = decimateEqualize(z, off, sps, g, muf);                      % <- + muf
    sym = demodQAM(y, M);
end

%% Blind LS channel gain from the matched-filtered preamble (no CSI oracle)

function g = estimateGain(z, i0, b, sps, span)
    preMF = z(i0 + span*sps + (0:numel(b)-1)*sps);          % chip j at i0 + span*sps + (j-1)*sps
    g = (b' * preMF) / (b' * b);
end

%% Decimate at symbol centers and equalize by the estimated gain

function [y, nSym] = decimateEqualize(z, off, sps, g, muf)
    % OLD: fixed grid, assumes perfect timing / matched clocks
    % nSym = floor((numel(z) - off + 1) / sps);
    % y    = z(off + (0:nSym-1)*sps) / g;
    nSym = numel(muf);
    t    = off + (0:nSym-1)'*sps + muf(:);        % tracked symbol centers
    y    = strobeAt(z, t) / g;
end

%% 16-QAM demod (UnitAveragePower must mirror tx's padMQAM grid scale)

function sym = demodQAM(y, M)
    sym = qamdemod(y, M, 'gray', UnitAveragePower=true);
end

%% Symbols -> bit stream (mirror of bit2int + reshape in tx)

function bits = sym2bits(sym, k)
    bits = reshape(int2bit(sym, k, true), [], 1);
end
