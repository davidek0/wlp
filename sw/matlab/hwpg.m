clear all; close all;

%% This is the sampling rate for the digital mixer, do not change
MasterClock_Rate=100000000;
%% Interpolation factor for the Transmitter
Interp_Factor=128;
CenterFreq = 10e6;
%% Decimation factor for the Receiver
Decimation_Factor=Interp_Factor; % Even integer in the range [4,256]
%% Sampling rate and time
fs=MasterClock_Rate/Interp_Factor;%sampling rate
dt=1/fs;
N=10000;%Numbr of samples in a frame
frame_time=N/fs;% Time for 1 frame
time=(0:dt:dt*(N-1))';


s_tx=(0.75*exp(1i*2*pi*0*time));



% s_tx=0.5;
RBW=1/frame_time;
NFFT = 2^nextpow2(N); % Next power of 2 from length of y

%% Setup the Tx
tx = comm.SDRuTransmitter(... 
    'Platform','N200/N210/USRP2',...
    'IPAddress','192.168.10.12',...
    'CenterFrequency',CenterFreq,...
    'EnableBurstMode',0,...
    'NumFramesInBurst',0,...
    'InterpolationFactor',Interp_Factor,...
    'MasterClockRate',MasterClock_Rate,...
    'TransportDataType','int16');

rx = comm.SDRuReceiver(...
    'Platform','N200/N210/USRP2',...
    'IPAddress','192.168.10.10',...
    'CenterFrequency',CenterFreq,...
    'EnableBurstMode',0,...
    'NumFramesInBurst',0,...
    'DecimationFactor',Decimation_Factor,...
    'SamplesPerFrame',N,...
    'MasterClockRate',MasterClock_Rate,...
    'TransportDataType','int16');
currentTime = 0;
for k=1:200 % a loop 
    tx(s_tx)
    %% Start the Rx
    [rx_data] = step(rx);
    rx_data=double(rx_data)/(2^16);
    [rx_dsb,f]=periodogram(rx_data,hamming(length(rx_data)),NFFT,fs,'centered');
    rx_dsb=10*log10(RBW*rx_dsb)+15;% In dBm
    figure(1);subplot(2,1,1);plot(time,real(rx_data),'r',time,imag(rx_data),'b');%ylim([-1 1]);grid;ylabel('V');hold on;
    figure(1);subplot(2,1,2);plot(f, rx_dsb);ylim([-120 10]);grid;ylabel('dBm');

    currentTime=currentTime+frame_time;
end
release(rx);
release(tx);

%% Placeholder for ber comparison
% txs = load("txBitsPadded.mat").txBitsPadded;
% n = min(length(txs), length(rxBits));
% ber = sum(txs(1:n) -= rxBits(1:n)) / n;
% disp(['BER = ', num2str(ber)]);


%%
[txw, txState] = tx;

%%
tx0 = comm.SDRuTransmitter(... 
    'Platform','N200/N210/USRP2',...
    'IPAddress','192.168.10.12',...
    'CenterFrequency',10e3,...
    'InterpolationFactor',8,...
    'TransportDataType','int16');
%%
rx0 = comm.SDRuReceiver(...
    'Platform','N200/N210/USRP2',...
    'IPAddress','192.168.10.10',...
    'CenterFrequency',10e3,...
    'DecimationFactor',8,...
    'TransportDataType','int16');
%%
tx0 = tx0(txw);

rx0= step(rx0);

[zs, rxState] = rx(rx0, false);
