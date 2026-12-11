%% main - baseband end-to-end sim: src -> tx -> ch -> rx -> viz
%
% Run from sw/matlab:
%   main        % image payload src(), 16-QAM, ch() at 20 dB SNR, viz dashboard
% Set M = 4 below for the QPSK robustness mode.
% Short debug frame: replace src() with src_text() in the two calls below
% (~600 random text bits -> a 2431-sample frame, ~210 symbols -> an eye
% diagram with a couple hundred traces instead of ~80k).
%
% tx() adds a pilot tone at txState.pilotFreq (default 2 MHz, outside the
% +-375 kHz signal band; pass 0 as tx's 5th arg and 0 as rx's 8th to disable).
% rx() finds it as the max of the PSD over both halves past a DC margin, derotates
% the capture before sync + matched filter (CFO-immune up to fs/2), and the
% fine stage cleans up the residual.
%
% Flow: src generates bits -> tx (Hamming(15,11) -> M-QAM -> Barker-13x2 preamble
% -> RRC pulse shaping -> pilot tone) -> ch.m synthetic Rician + AWGN channel
% -> rx (frame sync -> matched filter -> Gardner timing -> coarse CFO -> demod ->
% fine CFO -> Hamming decode) -> viz dashboard.

%% Modulation: M-QAM order, 16 for throughput, 4 (QPSK) for robustness
M = 16;
%% Preamble: Barker-13 x nBarkerRep (EVEN, default 2); rx() gets it via txState
nBarkerRep = 2;

%% Gen syms
% From src.m, run src()
sourceData = src();


%% Encode symbols and transmit through the channel
[txSignal, txState] = tx(sourceData, 5e6, M, true, 2e6, 0.05, nBarkerRep);   % pilotFreq/pilotAmp = tx defaults


%% Propagate through (synthetic) channel
[rxSignal, pathGains, channelState] = ch(txSignal);
channelState.pathGains = pathGains;


%% Clock recovery, downsampling, rx stuff
[rxSymbols, rxState] = rx(rxSignal, true, txState.M, txState.sps, txState.beta, txState.span, txState.fs, txState.pilotFreq, txState.nBarkerRep);
decodedData = rxState.decoded;

%% Viz
% Launch visualization dashboard with transmitted and decoded data
% (constellation/EVM plots take the actual QAM symbols, not the bit streams)
viz(txState.txSymbols, rxState.symsEq, sourceData, decodedData, txState, channelState, rxState);
