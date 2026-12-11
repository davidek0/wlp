% Code for RX of the system
close all;
clear;

params_ref;          % shared parameters

rxusrp = comm.SDRuReceiver(...
    'Platform','N200/N210/USRP2',...
    'IPAddress','192.168.10.10',...
    'CenterFrequency',5e6,...
    'EnableBurstMode',0,...
    'NumFramesInBurst',0,...
    'DecimationFactor',Interp_Factor,...
    'SamplesPerFrame',N,...
    'MasterClockRate',MasterClock_Rate,...
    'TransportDataType','int16');

%rxBB = txBB;     % first version: ideal channel(only step 5,6,10)
rx_data = double(step(rxusrp)) / 2^16;

t = (0:numel(rx_data)-1).' / fs;          % time axis in seconds
figure;
plot(t*1e3, real(rx_data), 'r', t*1e3, imag(rx_data), 'b');
xlabel('Time (ms)'); ylabel('Amplitude');
legend('I','Q'); grid on;

figure;
pwelch(rx_data, [], [], [], fs, 'centered');   % frequency axis from -fs/2 to +fs/2

% 0. Combine I and Q into a complex signal: z = I + 1j*Q


rxBB =rx_data(:);

%filter signal with bandpass

fc   = f_p + 0.1*BW + 20e3;                      % border: pilot + searchwindow + reserve (~250 kHz)
hLP  = fir1(100, fc/(fs/2));                     % linear phase, Hamming-Window
rxBB = conv(rxBB, hLP, 'same');
% 1. Digital downconversion: multiply by exp(-1j*2*pi*fIF*n/fs)

% 2. Lowpass filter (+ decimate to N samples per symbol)

% 3. Coarse frequency correction (optional)

Nfft     = 2^nextpow2(numel(rxBB));
rxBB_fft = fftshift(fft(rxBB, Nfft));
f        = (-floor(Nfft/2):ceil(Nfft/2)-1).' * fs/Nfft;
searchWidth = 0.1*BW;                        % search window for f_p
Ps        = movmean(abs(rxBB_fft).^2, round(1000*Nfft/fs));  % smoothing of maximum
mask      = abs(f - f_p) < searchWidth;
[~, kp]    = max(Ps .* mask);                                 % peak of envelope just in search window
f_peak    = f(kp);  df_coarse = f_peak - f_p;                  % coarse CFO estimate in Hz

figure;
plot(f/1e3, 20*log10(abs(rxBB_fft) + eps)); hold on;
plot(f_peak/1e3, 20*log10(abs(rxBB_fft(kp))), 'ro');
xline(f_p/1e3, '--k');
xlabel('Frequency (kHz)'); ylabel('|FFT| (dB)');
title(sprintf('Pilot peak at %.1f Hz -> \\Deltaf_{coarse} = %.1f Hz', f_peak, df_coarse));
grid on; xlim([-fs/2 fs/2]/1e3);

fprintf('Coarse CFO estimate (pilot): %.1f Hz (resolution %.1f Hz)\n', df_coarse, fs/Nfft);


% Nfft     = 2^nextpow2(numel(rxBB));                    % zero-padding -> finer resolution
% rxBB_fft = fftshift(fft(rxBB, Nfft));
% f        = (-floor(Nfft/2):ceil(Nfft/2)-1).' * fs/Nfft; % frequency axis -fs/2 ... +fs/2
% 
% % spectrum of rxBB^Mcfo: modulation disappears, peak sits at M*df
% rxBB_M_fft = fftshift(fft(rxBB.^Mcfo, Nfft));          % same phase for all symbols
% [~, kPeak] = max(abs(rxBB_M_fft));
% df_coarse  = f(kPeak) / Mcfo;                               % coarse CFO estimate in Hz
% 
% figure;
% subplot(2,1,1);
% plot(f/1e3, 20*log10(abs(rxBB_fft) + eps));
% xlabel('Frequency (kHz)'); ylabel('|FFT| (dB)');
% title('Spectrum of rxBB'); grid on; xlim([-fs/2 fs/2]/1e3);
% 
% subplot(2,1,2);
% plot(f/1e3, 20*log10(abs(rxBB_M_fft) + eps)); hold on;
% plot(f(kPeak)/1e3, 20*log10(abs(rxBB_M_fft(kPeak))), 'ro');
% xlabel('Frequency (kHz)'); ylabel('|FFT| (dB)');
% title(sprintf('Spectrum of rxBB^%d  ->  peak at %.1f Hz  ->  \\Deltaf_{coarse} = %.1f Hz', ...
%       Mcfo, f(kPeak), df_coarse));
% grid on; xlim([-fs/2 fs/2]/1e3);
% 
% fprintf('Coarse CFO estimate: %.1f Hz (resolution %.1f Hz)\n', df_coarse, fs/(Mcfo*Nfft));

% 3b. coarse CFO compensation
n    = (0:numel(rxBB)-1).';
rxBB = rxBB .* exp(-1j*2*pi*df_coarse*n/fs);

% 4. Detection of frame start: correlate with pulse-shaped preamble
%    -> frame start index and sampling offset

% 5. Matched filtering (RRC)
h       = rcosdesign(alpha, span, sps, 'sqrt');
matched = conv(rxBB, h);

% 6. Down sampling: start at the index from step 4, take every N-th sample
%start = span*sps + 1;

%Nsym = 2*Lpre + framesize;   
%rxSym  = matched(start : sps : start + sps*(Nsym-1));
s = RandStream('mt19937ar', 'Seed', seed);     % same seed for similar data
preBits = randi(s, [0 1], 2, Lpre);         % every symbols gets two rows per columns
preamble = ((1 - 2*preBits(1,:)) + 1j*(1 - 2*preBits(2,:))).' / sqrt(2);

L=Lpre*sps;
p=zeros(numel(matched)-2*L,1);
for i =1 : numel(p)
    a = matched(i:i+L-1);                            % original
    b = matched(i+L:i+2*L-1);                            % shifted about Lpre

    p(i) = sum(conj(a) .* b);       % correlation for frame detection
end

Nsym = 2*Lpre + framesize;
lastStart = numel(matched) - sps*(Nsym-1) - sps/2;      % whole frame has to fit in
[val, start] = max(abs(p(sps/2+1:lastStart)));
start = start + sps/2;
pPeak = p(start);


figure;
plot(abs(p)); hold on;
plot(start, abs(p(start)), 'ro', 'MarkerSize', 8, 'LineWidth', 1.5);
xlabel('Sample index'); ylabel('|p|');
title('Correlation for frame detection'); grid on;

% precise synchronisation with maximum symbol energy
% dRange = -sps/2 : sps/2;
% E = zeros(size(dRange));
% 
% for d = 1:numel(dRange)
%     idx  = start + dRange(d) + (0:Nsym-1)*sps;
%     E(d) = sum(abs(matched(idx)).^2);           % getting symbol with most energy to fine adjust sample start point
% end
% 
% [~, dBest] = max(E);
% start = start + dRange(dBest);
% new approach with preamble symbol energy:

% precise synchronisation: correlate with the KNOWN preamble (both copies),
% +-3 symbols -------------------
ref    = [preamble; preamble];
dth    = angle(pPeak)/L*sps;                       % CFO per symbol, removed before summing
rot    = exp(-1j*dth*(0:2*Lpre-1)).';
dRange = -4*sps : 4*sps;
C      = zeros(size(dRange));
for d = 1:numel(dRange)
    idx = start + dRange(d) + (0:2*Lpre-1)*sps;
    if idx(1) < 1 || start + dRange(d) + sps*(Nsym-1) > numel(matched), continue; end
    C(d) = abs(sum(conj(ref) .* matched(idx) .* rot));
end
[~, dBest] = max(C);
start = start + dRange(dBest);
%---------------------------

rxSym = matched(start+2*Lpre*sps : sps : start + sps*(Nsym-1)); % getting symbols from signal

% plotting of the complex numbers in I/Q constellation before any
% correction
figure;
plot(real(rxSym), imag(rxSym), '.');
axis equal; grid on;
xlabel('I'); ylabel('Q');
title('IQ-Konstellation before any correction');

t = (0:numel(rxSym)-1).' / Rs;          % time axis in seconds
figure;
plot(t*1e3, real(rxSym), 'r.', t*1e3, imag(rxSym), 'b.');
xlabel('Time (ms)'); ylabel('Amplitude');
legend('I','Q'); grid on;

figure;
pwelch(rxSym, [], [], [], Rs, 'centered');   % frequency axis from -fs/2 to +fs/2

% 7. Frequency and phase correction (preamble)
rxPre = matched(start+Lpre*sps : sps :  start+2*Lpre*sps-1); % preamble
rxPre2 = matched(start : sps :  start+2*Lpre*sps-1); % both first and second preamble

dphiSample = angle(pPeak) / L;         % cfo per sample (rad)
cfo        = dphiSample * fs / (2*pi);     % freq_offset in Hz
disp(cfo);

idPre = (start+Lpre*sps : sps :  start+2*Lpre*sps-1).';
idPre2 = (start : sps :  start+2*Lpre*sps-1).';
idSym = (start+2*Lpre*sps : sps : start + sps*(Nsym-1)).';

rxPre2_raw = rxPre2;                              % copy before fine CFO + phase correction (for IQ plot)
rxSym = rxSym .* exp(-1j*dphiSample*idSym);      % correct sample phase

% plotting of the complex numbers in I/Q constellation before phase
% correction
figure;
plot(real(rxSym), imag(rxSym), '.');
axis equal; grid on;
xlabel('I'); ylabel('Q');
title('IQ-Konstellation before phase correction');

rxPre2 = rxPre2 .* exp(-1j*dphiSample*idPre2);       % leave out for now
%because cfo is more precise and this is over-correcting

phi   = angle(sum(conj([preamble; preamble]) .* rxPre2));    % get phase offset from both preamble
rxSym = rxSym * exp(-1j*phi);                   % correct phase

% plotting of the complex numbers in I/Q constellation after phase
% correction
figure;
plot(real(rxSym), imag(rxSym), '.');
axis equal; grid on;
xlabel('I'); ylabel('Q');
title('IQ-Konstellation after phase correction');

% 8. Amplitude normalization (estimate gain from preamble)

rxSym = rxSym / mean(abs(rxPre));

mu    = 0.02;
theta = 0;
zOut  = zeros(size(rxSym));
thetaHist = zeros(size(rxSym)); 
for n = 1:numel(rxSym)
    z = rxSym(n) * exp(-1j*theta);     % rotate by the current estimate
    switch modType                     % hard decision gives the nearest point d
        case "QPSK"
            d = pskmod(pskdemod(z, M, pi/4, 'gray'), M, pi/4, 'gray');
        otherwise
            d = qammod(qamdemod(z, M, 'gray', 'UnitAveragePower', true), ...
                       M, 'gray', 'UnitAveragePower', true);
    end
    theta   = theta + mu * angle(z * conj(d));   % mu scales only the phase error
    zOut(n) = z;
    thetaHist(n) = theta;
end
rxSym = zOut;                          % pass this on to demodulation

figure; plot(thetaHist*180/pi); xlabel('symbol index'); ylabel('theta (deg)');
title('Tracked phase'); grid on;
% --- IQ diagram of the received preamble: before / after phase correction ---
g      = mean(abs(rxPre));                           % same gain as for the data
preRef = [preamble; preamble];                       % known preamble (both copies)
preBef = rxPre2_raw / g;                             % before fine CFO + phase correction
preAft = rxPre2 * exp(-1j*phi) / g;                  % after correction
ideal  = [1+1j; 1-1j; -1+1j; -1-1j] / sqrt(2);       % ideal preamble points
idxP   = (1:numel(preBef)).';                        % symbol index (colour = time)
evmB   = 20*log10(sqrt(mean(abs(preBef - preRef).^2)));
evmA   = 20*log10(sqrt(mean(abs(preAft - preRef).^2)));

figure;
subplot(1,2,1);
scatter(real(preBef), imag(preBef), 25, idxP, 'filled'); hold on;
plot(real(ideal), imag(ideal), 'kx', 'MarkerSize', 12, 'LineWidth', 2);
axis equal; grid on; xlim([-1.6 1.6]); ylim([-1.6 1.6]);
xlabel('I'); ylabel('Q');
title(sprintf('Preamble before correction (EVM %.1f dB)', evmB));

subplot(1,2,2);
scatter(real(preAft), imag(preAft), 25, idxP, 'filled'); hold on;
plot(real(ideal), imag(ideal), 'kx', 'MarkerSize', 12, 'LineWidth', 2);
axis equal; grid on; xlim([-1.6 1.6]); ylim([-1.6 1.6]);
xlabel('I'); ylabel('Q');
title(sprintf('Preamble after correction (EVM %.1f dB)', evmA));
cb = colorbar; cb.Label.String = 'Symbol index (time)';


% 9. Remove preamble and pilots
% not needed
% 10. Demodulation: 16-QAM decision -> bits -> characters
switch modType
    case "QPSK"
        symInt = pskdemod(rxSym, M, pi/4, 'gray');
    case {"16QAM", "64QAM", "256QAM"}
        symInt = qamdemod(rxSym, M, 'gray', 'UnitAveragePower', true);
end
rxBits = int2bit(symInt, k);   % each integer -> k bits, MSB first
rxBits = xor(rxBits(:), pn); % rx scrambler

% 10b. BER: compare with all TX frames, the one with the fewest errors is the one received
bitsPerFrame = framesize*k;
nTxFrames    = ceil(numel(txBits)/bitsPerFrame);
txPad        = [txBits; nan(nTxFrames*bitsPerFrame - numel(txBits), 1)];  % NaN = padding
txFrames     = reshape(txPad, bitsPerFrame, nTxFrames);

nErr = zeros(1, nTxFrames);
nBit = zeros(1, nTxFrames);
for fr = 1:nTxFrames
    valid    = ~isnan(txFrames(:, fr));          % padding symbols are not counted
    nBit(fr) = sum(valid);
    nErr(fr) = sum(rxBits(valid) ~= txFrames(valid, fr));
end

[ber, frIdx] = min(nErr ./ nBit);
fprintf('Received frame %d/%d  ->  BER = %.2e  (%d / %d bit errors)\n', ...
    frIdx, nTxFrames, ber, nErr(frIdx), nBit(frIdx));

% 11. bits -> chars
nChar   = floor(numel(rxBits)/8);                % char count
byteMat = reshape(rxBits(1:8*nChar), 8, nChar);  % MSB fist, 8 bits every column
rxAscii = (2.^(7:-1:0)) * byteMat;               % bin to dec number
rxText  = char(rxAscii);                         % number to char
disp(rxText);

% plotting of the complex numbers in I/Q constellation after all
% corrections
figure;
plot(real(rxSym), imag(rxSym), '.');
axis equal; grid on;
xlabel('I'); ylabel('Q');
title('IQ-Konstellation after all corrections');