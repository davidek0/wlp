% Code for TX of the system
close all;
clear;

params_ref;

%% Setup the Tx
txusrp = comm.SDRuTransmitter(... 
    'Platform','N200/N210/USRP2',...
    'IPAddress','192.168.10.12',...
    'CenterFrequency',5e6,...
    'EnableBurstMode',0,...
    'NumFramesInBurst',0,...
    'InterpolationFactor',Interp_Factor,...
    'MasterClockRate',MasterClock_Rate,...
    'TransportDataType','int16');

disp(text);

% --- Data to bitstream ---
% ascii = uint8(text);
% binChar = dec2bin(ascii, 8);
% bits = reshape((binChar - '0').', 1, []); % reshape the matrix into a bit stream
% bits = [bits(:); zeros(mod(-numel(bits), k), 1)]; % reshaping and padding the vector

nCharFrame = framesize*k/8;                                    % char per frame
textPad    = [text, repmat(' ', 1, mod(-numel(text), nCharFrame))];  % fill up with space to a full frame
ascii   = uint8(textPad);
binChar = dec2bin(ascii, 8);
bits = reshape((binChar - '0').', [], 1);                      % bitstream as column
bitsPerFrame = framesize*k;
bits = reshape(double(xor(reshape(bits, bitsPerFrame, []), pn)), [], 1);  % scramble per frame with pn

% --- Bitstream to symbol ---

B   = reshape(bits, k, []);
sym = (2.^(k-1:-1:0)) * B; % map the bits to a symbol

switch modType
    case "QPSK"
        iq = pskmod(sym, M, pi/4, 'gray');
    case {"16QAM", "64QAM", "256QAM"}
        iq = qammod(sym, M, 'gray', 'UnitAveragePower', true);
end

% --- Symbol to frame ---
if numel(iq) <= framesize % map symbols to one frame and pad
    numFrames = 1;
    paddedIq = [iq(:); zeros(framesize - numel(iq), 1)];
    frames = reshape(paddedIq, framesize, []);
else % map symbols to several frames and pad
    numFrames = ceil(numel(iq) / framesize);
    paddedIq = [iq(:); zeros(numFrames * framesize - numel(iq), 1)];
    frames = reshape(paddedIq, framesize, numFrames);
end

% --- Preamble for frame detection ---
s = RandStream('mt19937ar', 'Seed', seed);     % same seed for similar data
preBits = randi(s, [0 1], 2, Lpre);         % every symbols gets two rows per columns

preamble = ((1 - 2*preBits(1,:)) + 1j*(1 - 2*preBits(2,:))).' / sqrt(2);

% --- Upsampling and filtering ---
txFrame = zeros(framesize + 2*Lpre, numFrames);
for n=1:numFrames
        txFrame(:,n) = [preamble;[preamble(:) ; frames(:, n)]]; % merge preamble with frame
        % the preamble can be correlated in rx with a time offset with itself
end
txBB    = upfirdn(txFrame, h, sps);   

% --- Pilot symbols ---
% Pilot symbol for frequency offset, phase offset

f_p = BW/2 + 0.2 * BW;         % pilotfreq.
Np    = 2*Lpre*sps;                            % preamble in samples (512)
A_p   = 0.3 * sqrt(mean(abs(txBB(:)).^2));    % % amplitude relative to signal power
t     = (0:Np-1).' / fs;                      % time in s
win   = 0.5 - 0.5*cos(2*pi*(0:Np-1).'/(Np-1)); % Hann-Window against jumps at the edge
p0    = A_p * win .* exp(1j*2*pi*f_p*t);
pilot = zeros(size(txBB));
pilot(1:Np,:) = repmat(p0, 1, size(txBB,2));
txBB = txBB + pilot; % adding pilot to signal

% --- Modulate on I and Q component ---
txBB = A * txBB / max(abs([real(txBB(:)); imag(txBB(:))])); % determine the maximum amplitude by norming over the symbols


% --- send the data ---
disp('Transmitting... press Ctrl+C to stop');
while true
    for jj = 1:numFrames
        underrun = txusrp(txBB(:, jj));
        if underrun
            warning('Underrun');
        end
    end
end