%% D.E.
function [zs, rxState] = rx(ys, vizMode, M, b, sps, beta, span)
    arguments
        ys;
        vizMode = false;                                       % set true (or call with 4 args) for plots

        M = 16;
        b = comm.BarkerCode(Length=13, SamplesPerFrame=13*2); % ±1 chips, symbol rate
        sps  = 8;                                              % must match tx
        beta = 0.35;
        span = 8;
    end

    b  = b();
    b  = b(:);
    nP = numel(b);
    k  = log2(M);
    h  = rcosdesign(beta, span, sps);  h = h(:);              % RRC pulse, same as tx
    p  = conv(upsample(b, sps), h) * sqrt(sps);  p = p(:);     % preamble as actually transmitted

    ys = ys(:);

    %% 1) Frame sync at sample rate: correlate with the preshaped preamble.
    %    conv(..., 'valid') index i is the start of the window ys(i : i+Lp-1).
    %    The frame starts the packet, so take the FIRST window that clears a
    %    threshold (plain argmax can lock onto a payload false peak); fall back
    %    to argmax if nothing clears.
    Lp = numel(p);
    if numel(ys) < Lp
        zs = [];  rxState = struct('frameFound', false);  return;
    end
    c   = conv(ys, flip(conj(p)), 'valid');
    hit = find(abs(c) >= 0.5 * sum(abs(p).^2), 1);
    if isempty(hit)
        [~, hit] = max(abs(c));
    end
    i0 = hit;                                                   % sample index of preamble start

    %% 2) RRC matched filter -> raised-cosine, ISI-free at symbol centers.
    %    (No per-sample derotation: the channel is static, so any constant
    %    phase offset is absorbed by the complex gain estimate below.)
    z = conv(ys, flip(conj(h)));

    %% 3) Blind channel gain estimate from the matched-filtered preamble.
    %    Chip j sits at z(i0 + span*sps + (j-1)*sps).
    preMF = z(i0 + span*sps + (0:nP-1)*sps);
    g  = (b' * preMF) / (b' * b);                               % LS estimate, no CSI oracle

    %% 4) Decimate the payload at symbol centers and equalize
    off  = i0 + span*sps + nP*sps;                              % first payload symbol in z
    nSym = floor((numel(z) - off + 1) / sps);
    y    = z(off + (0:nSym-1)*sps) / g;

    %% 5) 16-QAM demod
    sym = qamdemod(y, M, 'gray');

    %% 6) Symbols -> bit stream (mirror of bit2int + reshape in tx)
    bits = reshape(int2bit(sym, k, true), [], 1);

    %% 7) Hamming decode
    zs = decode(bits, 15, 11);

    %% State export: field names chosen so viz.m can dig them out
    rxState = struct( ...
        'rxSignal',  y, ...                % symbol-rate payload, equalized (viz finds 'y')
        'fs',        sps, ...              % sample rate in units of the symbol rate
        'sps',       sps, ...
        'frameFound', true, ...
        'frameStart', i0, ...              % sample index of preamble start
        'freqOffset', 0, ...               % static channel: constant phase absorbed by gain
        'gainEstimate', g, ...             % complex channel estimate from preamble
        'symsRaw',   z(off + (0:nSym-1)*sps), ...  % symbol-rate payload, pre-equalization
        'symsEq',    y, ...
        'bits',      bits, ...             % Hamming-encoded bits (pre-decode)
        'decoded',   zs);

    %% Visualizations (only when asked; viz.m is untouched)
    if vizMode
        rxViz(rxState, k);
    end
end

%% Local plotting shim: maps rxState onto viz.m's dispatchers

function rxViz(s, k)
    viz('constellation', s.symsEq, s.symsRaw, k);   % equalized vs raw, ideal grid
    viz('evm',          s.symsEq, s.symsRaw, k);
end
