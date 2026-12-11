%shared params
Interp_Factor=64; % for a frequency of 2*781.25 kHz
MasterClock_Rate=100000000;
fs=MasterClock_Rate/Interp_Factor;
%N=1000000;
A = 0.4; % amplidute for the usrp
framesize = 200; % Symbols per frame
seed = 1895; % seed for the preamble
modType = "256QAM"; % used modulation scheme
modOrder = dictionary(["QPSK" "16QAM" "64QAM" "256QAM"],... % different modulations
    [4   16   64   256]);
M = modOrder(modType);
Mcfo = 4;
k = log2(M);
alpha=0.3;
sps  = 8;                                   % samples per symbol
span = 10;                                  % RRC length in symbols
h    = rcosdesign(alpha, span, sps, 'sqrt');% RRC filter, shared by TX and RX
Lpre = 64;                                  % preamble length in symbols
Rs = fs/sps;                                % symbol rate
Decimation_Factor = Interp_Factor;          % RX uses the same rate as TX
frameSamples = (2*Lpre + framesize)*sps + span*sps;  % samples in one TX frame
N = 4*frameSamples + 1000;                  % RX capture length: at least 2 frames
BW = (1+alpha)*Rs;                          % occupied bandwidth
assert(BW <= 5e6, 'Bandwidth %.2f MHz exceeds 5 MHz', BW/1e6);

% text generation (reproducible: same text in TX and RX)
% alphabet = ['A':'Z' 'a':'z' '0':'9' ' '];
% sText    = RandStream('mt19937ar', 'Seed', seed+1);
% nChar    = 100;
% text     = alphabet(randi(sText, numel(alphabet), 1, nChar));

% fixed repeating message
msg        = 'Shrek and Donkey are King!   ';
nCharFrame = framesize*k/8;
text       = repmat(msg, 1, ceil(nCharFrame/numel(msg)));
text       = text(1:nCharFrame);

% reference bits for the BER (without padding)
txBits = reshape((dec2bin(uint8(text), 8) - '0').', [], 1);

% scrambler
pn = randi(RandStream('mt19937ar','Seed',seed+2), [0 1], framesize*k, 1);

% freq. of pilot
f_p         = BW/2 + 0.2*BW;                 % same pilotfreq. like in tx


