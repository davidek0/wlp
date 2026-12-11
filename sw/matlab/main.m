%% D.E

% Main flow: src generates syms
% -> tx encodes data and ch
% -> ch.m placeholder for real channel
% -> rx decodes
% -> viz spins up a visualization dashboard

%% Modulation: M-QAM order, 16 for throughput, 4 (QPSK) for robustness
M = 16;

%% Gen syms
% From src.m, run src()
sourceData = src();


%% Encode symbols and transmit through the channel
[txSignal, txState] = tx(sourceData, 5e6, M, false);


%% Propagate through (synthetic) channel
[rxSignal, pathGains, channelState] = ch(txSignal);
channelState.pathGains = pathGains;


%% Clock recovery, downsampling, rx stuff
[rxSymbols, rxState] = rx(rxSignal, false, txState.M, txState.sps, txState.beta, txState.span, txState.fs);
decodedData = rxState.decoded;

%% Viz
% Launch visualization dashboard with transmitted and decoded data
% (constellation/EVM plots take the actual QAM symbols, not the bit streams)
viz(txState.txSymbols, rxState.symsEq, sourceData, decodedData, txState, channelState, rxState);
