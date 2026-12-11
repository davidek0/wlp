function [wtx, txState] = tx(xs, fs, M, debug, pilotFreq, pilotAmp, nBarkerRep)
    arguments
        xs = src();
        % fs -- sample rate
        % The sample rate will determine the bandwidth of the (sampled) signal.
        % We declare a 10 MHz double banded signal BW (10/2=5 MHz pos range)...
        % The max freq we measure is at half of fs...
        % --> set fs = 10 MHz
        % fs = 10e6;
        fs = 5e6;
        M = 16;
        debug = false;
        % Pilot tone for RX coarse CFO: a complex exp placed OUTSIDE the signal
        % band (99% of wtx power is within +-315 kHz at fs=5 MHz). Keep it below
        % fs/2 = 2.5 MHz - a "3 MHz" tone would alias to -2 MHz. 0 disables.
        pilotFreq = 2e6;    % Hz
        pilotAmp  = 0.05;   % absolute; wtx RMS here is ~0.088 (2^-3.5). Must be
                            % strong enough that the tone beats the Barker
                            % preamble's spectral lines per FFT bin; 0.05 keeps
                            % the sync score ~0.77 (> tau 0.64)
        nBarkerRep = 2;     % Barker-13 repeats in the preamble; EVEN (rx splits
                            % into two halves); must match the rx side
    end

    %% Source encode and fetch binary stream

    % inputstream = src;

    % Source coding is not done on JPEG, already source coded...
    % xs, codeBook = source_enc(inputstream);
    % xs = inputstream;
    
    %% Channel encode
    % Hamming(15,11) channel coding on the binary payload

    bits = double(xs(:));                        % cast here; encode/bit2int want consistent doubles
    [bits, padMsg] = alignFrame(bits, 15, 11, M);
    cws = encode(bits, 15, 11);
    if debug
        fprintf('payload: %d bits, padded %d -> %d\n', numel(xs), padMsg, numel(bits));
    end
    % cws = encode(xs(:), 15, 11);
    
    
    %% QAM-modulate
    xmap = padMQAM(cws, M);

    
    %% Add a cyclic prefix for delay spread mitigation
    % xCP = attachCP(xmap);
    % xs = xCP(:);
    % CP is redundant: Ts = 1/Rs = 800 ns so 100 ns spread doesn't echo
    xs = xmap(:);

    
    %% Barker preamble for frame sync + coarse frequency correction.
    % Bipolar ±1 real chips, same amplitude scale as the QAM grid,
    % so they can ride in the same waveform. Added AFTER modulation.
    barkerCode = comm.BarkerCode(Length=13, ...
        SamplesPerFrame=13*nBarkerRep);
    
    xs = [barkerCode(); xs];
    
    if debug
        disp(xs(end:barkerCode.Length+50))
    end

    [wtx, sps, beta, span] = rccUpsample(xs, 10, 0.50, 8);
    Rs = fs / sps; %  (symbol rate)shaped signal occupies Rs·(1+β) = 1.25e6 × 1.35 ≈ 1.7 MHz total

    %% Pilot tone: rides outside the signal band, RX hunts for it to get the
    %% coarse CFO (fMeas - pilotFreq). Small amplitude so its energy in the
    %% sync windows barely dents the normalized sync score.
    if pilotFreq ~= 0
        wtx = wtx + pilotAmp * exp(1j*2*pi*pilotFreq/fs * (0:numel(wtx)-1)');
    end



    % State export: field names chosen so viz.m can dig them out
    txState = struct( ...
        'txSignal',   wtx, ...        % the actual waveform, unit RMS
        'txSymbols',  xmap(:), ...
        'M',          M, ...          % QAM order (viz derives bits/symbol from this)
        'fs',         fs, ...          % 10 MHz, radio rate
        'Rs',         Rs, ...          % 1.25 MHz
        'sps',        sps, 'beta', beta, 'span', span, ...
        'pilotFreq',  pilotFreq, ...        % Hz, 0 = no pilot; rx() hunts for it
        'preLen',     barkerCode.Length*nBarkerRep, ...  % Barker chips at front
        'nBarkerRep', nBarkerRep, ...                  % rx() builds its templates from this
        'padMsg',     padMsg, ...      % zero bits to strip after decode
        'pairDelaySym', span);         % TX+RX matched filter delay

    if debug
        figure; scatterplot(xmap, 1, 0, "b.");  title("Constellation");
        figure; pspectrum(wtx, fs);             title("Shaped spectrum, expect ~1.7 MHz");
    end
end

function xCP = attachCP(xmap, cpLen)
    arguments
        xmap;
        % Typically, CP len would reflect multipath delay spread
        % This would tank signal reflections, otherwise causing ISI
        % We have no measure of the delay spread.
        % IEEE P 802.11-97/125 says Median Delay Spread ~ 40 nanosec indoor
        % Our symbol time is Ts = 1/Rs = 1/bandwidth (?) = 10e-6 s = 100 ns
        % So we cover the delay spread with a single cyclic prefix
        cpLen = 1;
    end
    xCP = [xmap(end-cpLen+1:end); xmap];

end

function [bits, padMsg, unit] = alignFrame(bits, n, k, M)
    % Pad the payload so both the hamming grid (k) and the QAM grid (log2(M)) align.
    % unit = k * kSym / gcd(n, kSym)  is the smallest payload length satisfying both:
    %   - divisible by k          -> whole codewords
    %   - (unit/k)*n divisible by kSym -> whole QAM symbols, no ragged tail anywhere
    arguments
        bits;  n = 15;  k = 11;  M = 16;
    end
    kSym   = log2(M);
    unit   = k * kSym / gcd(n, kSym);   % (15,11,16) -> 44
    padMsg = mod(-numel(bits), unit);   % works for any input length incl. 0 or aligned
    bits   = [bits; zeros(padMsg, 1)];
end


function xmap = padMQAM(cws, M)
    arguments
        cws;  M = 16;
    end
    kSym = log2(M);
    pad   = mod(-numel(cws), kSym);
    assert(pad == 0, 'padMQAM: misaligned codewords, alignFrame missing upstream?')
    sym  = double(bit2int(reshape(cws, kSym, []), kSym, true));   % msbfirst=true is the default; 3rd arg is positional, not a name-value
    xmap = qammod(sym, M, "gray", InputType="integer", UnitAveragePower=true);
end

function [wtx, sps, beta, span] = rccUpsample(xs, sps, beta, span)
    arguments
        xs;
        sps  = 10;        %changed                   % samples per symbol
        beta = 0.50;      %changed                  % RRC rolloff factor
        span = 8;                           % RRC filter span, in symbols
    end
    h = rcosdesign(beta, span, sps);
    wtx = upfirdn(xs, h, sps); % Is adding sps here essentially "doubling up" bcs the h takes sps
    wtx = wtx / sqrt(mean(abs(wtx).^2));   % unit RMS; USRP gain sets power
    wtx = wtx / 2^3.5;
    
    %%% Discarded
    % h    = rcosdesign(beta, span, sps); % comm toolbox
    % xs   = conv(upsample(xs, sps), h);  % zero-stuff, then pulse-shape (removes images)
    % xs   = xs(:) * sqrt(sps);           % column output; undo the 1/sps power drop from zero-stuffing
end