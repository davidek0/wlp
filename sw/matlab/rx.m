%% D.E.
function [zs, rxState] = rx(ys, debug, M, sps, beta, span, fs)
    arguments
        ys;
        debug = false;                                     % true -> console logs + graphs
        M = 16;
        sps  = 8;                                          % must match tx
        beta = 0.35;                                       % RRC rolloff, must match tx
        span = 8;                                          % RRC span in symbols, must match tx
        fs   = 10e6;                                       % host sample rate (Hz); sets the Hz scale of freqOffset
    end

    %% Preamble + matched-filter construction (mirrors tx's rccUpsample)
    % Barker-13 x2 chips, shaped by the same RRC pulse the payload rides on,
    % so the sync correlator sees the preamble as actually transmitted.
    barkerCode = comm.BarkerCode(Length=13, SamplesPerFrame=13*2);
    [b, p, h] = preamble(barkerCode, sps, beta, span); % Note: b is unchanged in preamble fnc (just sent back to us).
    nP = numel(b);
    k  = log2(M);

    ys = ys(:);

    %% 1) Frame sync at sample rate: correlate with the preshaped preamble.
    %    conv(..., 'valid') index i is the start of the window ys(i : i+Lp-1).
    %    The frame starts the packet, so take the FIRST window that clears a
    %    threshold (plain argmax can lock onto a payload false peak); fall back
    %    to argmax if nothing clears.
    Lp = numel(p);
    if numel(ys) < Lp
        if debug
            fprintf('rx sync: frame too short (%d < %d samples), no sync\n', numel(ys), Lp);
        end
        zs = [];  rxState = struct('frameFound', false);  return;
    end
    [i0, c, hit] = frameSync(ys, p);
    if debug
        fprintf('rx sync: i0=%d, threshold hit=%d, corr peak=%.1f (thresh=%.1f)\n', ...
            i0, ~isempty(hit), max(abs(c)), 0.5*sum(abs(p).^2));
    end

    %% 2) RRC matched filter -> raised-cosine, ISI-free at symbol centers.
    z = matchedFilter(ys, h);

    %% 3) Coarse CFO, integer Hz: the two identical 13-chip Barker halves of the
    %    preamble give an estimate unambiguous for |f| < fs/(2*13*sps) (~48 kHz
    %    at fs=10 MHz, sps=8) but noisy (~hundreds of Hz at 20 dB). Refine on an
    %    integer-Hz grid around it, scored by EVM of the first payload symbols,
    %    then per-sample derotate the whole frame.
    off = i0 + span*sps + nP*sps;                           % first payload symbol in z
    [fHz, z] = cfoCoarse(z, i0, b, off, sps, span, M, fs);
    if debug
        fprintf('rx cfo coarse: %+.1f Hz\n', fHz);
    end

    %% 4) First demod pass: blind gain -> decimate at symbol centers -> 16-QAM
    [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M);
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
        [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M);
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
        'freqOffset', fHz, ...             % total CFO estimate (coarse + fine), Hz at host rate
        'gainEstimate', g, ...             % complex channel estimate from preamble
        'symsRaw',   z(off + (0:nSym-1)*sps), ...  % symbol-rate payload, pre-equalization
        'symsEq',    y, ...
        'bits',      bits, ...             % Hamming-encoded bits (pre-decode)
        'decoded',   zs);

    %% Debug graphs (only when asked; the viz.m dashboard in main.m is untouched)
    %    Reuse one named figure per plot (find-or-create, like viz.m's getFig) -
    %    a bare figure('Name',...) would spawn a NEW figure every frame and
    %    bury the constellation under a stack of sync plots.
    if debug
        fig = getNamedFig('rx frame sync');
        plot(abs(c)); hold on; grid on;
        yline(0.5*sum(abs(p).^2), 'r--', 'threshold');
        xline(i0, 'g', sprintf('i0=%d', i0));
        title('Preshaped-preamble correlation'); xlabel('sample index'); ylabel('|corr|');
        rxViz(rxState, k);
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

function [b, p, h] = preamble(barkerCode, sps, beta, span)
    b = barkerCode();  b = b(:);                            % ±1 chips, symbol rate
    h = rcosdesign(beta, span, sps);  h = h(:);             % RRC pulse, same as tx
    % p = conv(upsample(b, sps), h) * sqrt(sps);  p = p(:);   % preamble as actually transmitted
    p = upfirdn(b, h, sps) * sqrt(sps); p = p(:);
end

%% Frame sync: first correlation window clearing the threshold, argmax fallback.
%  The first threshold crossing is the RISING EDGE of the correlation peak; when
%  the frame starts mid-buffer (unsynchronized burst capture) that can be up to
%  numel(p) samples before the true peak, which shifts the whole decimation grid
%  by a constant offset and smears every symbol (ISI blob). So after the first
%  crossing, take the PEAK of the first cleared cluster instead.

function [i0, c, hit] = frameSync(ys, p)
    c   = conv(ys, flip(conj(p)), 'valid');
    hit = find(abs(c) >= 0.5 * sum(abs(p).^2), 1);
    if isempty(hit)
        [~, i0] = max(abs(c));
    else
        last = min(hit + numel(p), numel(c));
        [~, pk] = max(abs(c(hit:last)));
        i0 = hit + pk - 1;
    end
end

%% RRC matched filter (full conv; symbol centers are read out later)

function z = matchedFilter(ys, h)
    z = conv(ys, flip(conj(h)));
end

%% Coarse CFO (integer Hz) + per-sample derotation. The 26-chip preamble is two
%  identical 13-chip Barker halves nRep*sps samples apart, so the phase between
%  the two coherently correlated halves is 2*pi*f*nRep*sps (unambiguous for
%  |f| < 1/(2*nRep*sps) cycles/sample). That estimate is noisy (~hundreds of Hz
%  at 20 dB), so refine on an integer-Hz grid around it, scored by EVM of the
%  first nScore payload symbols, then derotate the whole frame per sample.

function [fHz, z] = cfoCoarse(z, i0, b, off, sps, span, M, fs)
    nRep   = numel(b) / 2;                                  % 13 % TODO: remove hardcoded 2 so we can send more repeated frames if we want.
    pre    = z(i0 + span*sps + (0:2*nRep-1)*sps);           % MF'd preamble chips; Why (i0 + span*sps)(2*nrep-1)*sps
    c1     = b(1:nRep)'        * pre(1:nRep);               % half 1 vs b13
    c2     = b(nRep+1:2*nRep)' * pre(nRep+1:2*nRep);         % half 2 vs b13
    f0     = round(angle(c2 * conj(c1)) / (2*pi*nRep*sps) * fs);  % preamble estimate, Hz %TODO: understand...
    nScore = min(1024, floor((numel(z) - off + 1) / sps));  % symbols used for scoring
    seg    = z(1 : off + nScore*sps);                       % prefix covering them
    bestEVM = inf;  fHz = f0;
    for fc = f0 + (-1500:15:1500)                           % integer-Hz grid around f0
        zs  = derotatePerSample(seg, fc, fs);
        g   = estimateGain(zs, i0, b, sps, span);
        y   = decimateEqualize(zs, off, sps, g);  y = y(1:nScore);
        sy  = demodQAM(y, M);
        ref = qammod(sy, M, 'gray', InputType='integer', UnitAveragePower=true);
        evm = mean(abs(y - ref).^2);
        if evm < bestEVM
            bestEVM = evm;  fHz = fc;
        end
    end
    z = derotatePerSample(z, fHz, fs);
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

%% One demod pass: blind gain from preamble -> decimate at symbol centers -> QAM

function [g, y, nSym, sym] = demodPass(z, i0, b, off, sps, span, M)
    g   = estimateGain(z, i0, b, sps, span);
    [y, nSym] = decimateEqualize(z, off, sps, g);
    sym = demodQAM(y, M);
end

%% Blind LS channel gain from the matched-filtered preamble (no CSI oracle)

function g = estimateGain(z, i0, b, sps, span)
    preMF = z(i0 + span*sps + (0:numel(b)-1)*sps);          % chip j at i0 + span*sps + (j-1)*sps
    g = (b' * preMF) / (b' * b);
end

%% Decimate at symbol centers and equalize by the estimated gain

function [y, nSym] = decimateEqualize(z, off, sps, g)
    nSym = floor((numel(z) - off + 1) / sps);
    y    = z(off + (0:nSym-1)*sps) / g;
end

%% 16-QAM demod (UnitAveragePower must mirror tx's padMQAM grid scale)

function sym = demodQAM(y, M)
    sym = qamdemod(y, M, 'gray', UnitAveragePower=true);
end

%% Symbols -> bit stream (mirror of bit2int + reshape in tx)

function bits = sym2bits(sym, k)
    bits = reshape(int2bit(sym, k, true), [], 1);
end

%% Local plotting shim: maps rxState onto viz.m's dispatchers

function rxViz(s, k)
    viz('constellation', s.symsEq, s.symsRaw, k);   % equalized vs raw, ideal grid
    viz('evm',          s.symsEq, s.symsRaw, k);
end
