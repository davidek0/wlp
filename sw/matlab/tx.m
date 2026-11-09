function [xs, txState] = tx()

    inputstream = src;

    % Source coding is not done on JPEG, already source coded...
    % xs, codeBook = source_enc(inputstream);
    xs = inputstream;
    
    % Hamming(15,11) channel coding on the binary payload
    cw = encode(xs(:), 15, 11);
    
    % Bits to symbols: group 4 codeword bits -> integer 0..15
    k = 4;

    pad = mod(-numel(cw), k);
    
    if pad ~= 0
        cw = [cw; zeros(pad, 1)];
    end

    sym = bit2int(reshape(cw, k, []), k, true);
    
    % 16-QAM modulation (Gray-coded). Output is bipolar complex symbols.
    xmap = qammod(sym, 2^k, "gray", InputType="integer");
    
    % Barker preamble for frame sync + coarse frequency correction.
    % Bipolar ±1 real chips, same amplitude scale as the QAM grid,
    % so they can ride in the same waveform. Added AFTER modulation.
    N_barkerrepeat = 2;
    barkerCode = comm.BarkerCode(Length=13, ...
        SamplesPerFrame=13*N_barkerrepeat);
    
    xs = [barkerCode(); xmap(:)];

    %% Up-sample + RRC pulse shaping (last baseband step, before the USRP)
    sps  = 8;                           % samples per symbol
    beta = 0.35;                        % RRC rolloff factor
    span = 8;                           % RRC filter span, in symbols
    h    = rcosdesign(beta, span, sps); % comm toolbox
    xs   = conv(upsample(xs, sps), h);  % zero-stuff, then pulse-shape (removes images)
    xs   = xs(:) * sqrt(sps);           % column output; undo the 1/sps power drop from zero-stuffing

    % State export: field names chosen so viz.m can dig them out
    txState = struct( ...
        'txSignal',  xs, ...            % upsampled, RRC-shaped waveform
        'txSymbols', xmap(:), ...       % 16-QAM symbols before pulse shaping
        'sps',       sps, ...
        'fs',        sps, ...           % sample rate in units of the symbol rate
        'beta',      beta, ...
        'span',      span);
end