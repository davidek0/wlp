%% D.E

% Main flow: src generates syms
% -> tx encodes data and ch
% -> ch.m placeholder for real channel
% -> rx decodes
% -> viz spins up a visualization dashboard

%% Gen syms
% From src.m, run src()
[txSymbols, sourceData] = src();


%% Encode symbols and transmit through the channel
[txSignal, txState] = tx(txSymbols, sourceData);


%% Propagate through (synthetic) channel
[rxSignal, channelState] = ch(txSignal, txState);


%% Clock recovery, downsampling, rx stuff
[rxSymbols, rxState] = rx(rxSignal, channelState);
decodedData = rxState.decodedData;

%% Viz
% Launch visualization dashboard with transmitted and decoded data
viz(txSymbols, rxSymbols, sourceData, decodedData, txState, channelState, rxState);

