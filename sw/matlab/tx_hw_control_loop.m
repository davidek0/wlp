%% tx_hw_control_loop - TX side of the hardware link (run on the TX host).
%
% Builds one baseband frame with tx() (same pipeline as main.m, no channel),
% constructs a comm.SDRuTransmitter directly (course-example style), then loops
% transmitting the frame until maxFrames is reached (default: forever, Ctrl+C).
% The RX side runs separately on its own host: rx_hw_control_loop.m.
%
% Run from sw/matlab on the TX host, e.g.:
%   tx_hw_control_loop()                                          % defaults
%   tx_hw_control_loop('M', 4, 'maxFrames', 100, 'debug', true)   % QPSK, 100 frames
%   tx_hw_control_loop('CFO', 10e3)   % inject a 10 kHz baseband offset to test the
%                                     % RX pilot-seeded coarse + fine CFO correction
%                                     % over cable (RX prints CFO per frame; expect
%                                     % "CFO = +10000.0 Hz, BER = 0")
% (options are classic 'Name',value pairs, parsed manually - arguments-block
%  name matching does not apply to pairs typed at the command window)
% M and nBarkerRep must match the RX host's exactly (both sides build the frame from
% the same tx() parameters), and both
% hosts must build the SAME frame: rx_hw_control_loop sizes SamplesPerFrame from its
% own local tx(src(), ...) call - if you swap src() for src_text() below (short
% debug frame: ~600 bits -> 2431 samples, ~210 symbols), swap it on the RX host too.
%
% Pilot tone: tx() adds a tone at txState.pilotFreq (default 2 MHz, outside the
% +-375 kHz signal band at fs = 5 MHz; 0 disables). rx() takes the max of the PSD
% over both halves past a DC margin (the tone aliases across Nyquist at large CFO),
% wraps the estimate to +-fs/2, and derotates the capture BEFORE sync and the
% matched filter - so sync and demod work up to |CFO| < fs/2 = 2.5 MHz.
% Both loops pass txState.pilotFreq through to rx() automatically.
% debug=true additionally: a PAPR log, an offline self-check (the exact frame
% run through the full rx() pipeline BEFORE the radio - if it fails, the fault
% is in the frame, not the link), and a per-frame txLog in the base workspace
% (frame #, wall clock, send time).
%
% HW interaction follows the course example (course-material/Tx_Rx_Example.m):
%  - MasterClockRate 100e6 is fixed by the N210 over GbE ("do not change").
%  - EnableBurstMode + NumFramesInBurst=1: one step() call sends one frame.
%  - TransportDataType 'int16': keep |frame| <= 1 (full scale).
% Three deviations, forced by our link (not by the radio):
%  - SamplesPerFrame = numel(wtx): step() rejects any other frame length
%    (this is what used to lose the bitstream).
%  - InterpolationFactor = MCR/fs: the host rate must equal txState.fs
%    (5 MHz), the rate the waveform was pulse-shaped for.
%  - CenterFrequency: baseband (0), like the course example's TX - the
%    upconverting PCB provides the RF carrier, and the card's safe range is
%    low (it errored above ~30 MHz). TX and RX MUST use the same value; the
%    course example's RX=1000 was a mismatched placeholder, do not copy it.
%    (If the radio rejects DC, use a small identical IF, e.g. 1e6, on both.)

function tx_hw_control_loop(varargin)
    p = nvPairs(struct( ...
        'IPAddress',       '192.168.10.12', ...   % TX USRP
        'CenterFrequency', 0, ...                % Hz - baseband; MUST match the RX USRP
        'MasterClockRate', 100e6, ...            % Hz, N210 max over GbE
        'M',               16, ...                % QAM order: 16, or 4 (QPSK) for robustness
        'CFO',             0, ...                 % Hz - test offset injected digitally at baseband
        'nBarkerRep',      2, ...                 % Barker-13 preamble repeats (EVEN); MUST match the RX host
        'maxFrames',       inf, ...              % inf = loop until Ctrl+C
        'debug',           true), varargin);

    %% Build the baseband frame: src -> Hamming(15,11) -> M-QAM -> Barker -> RRC
    [wtx, txState] = tx(src(), 5e6, p.M, p.debug, 2e6, 0.05, p.nBarkerRep);   % pilotFreq/pilotAmp = tx defaults
    wtx = wtx(:);
    frameLen = numel(wtx);
    interp = round(p.MasterClockRate / txState.fs);   % host rate = MCR/interp = txState.fs
    papr = max(abs(wtx)) / sqrt(mean(abs(wtx).^2));   % peak-to-average of the shaped frame
    if max(abs(wtx)) > 1   % RRC-shaped QAM peaks above unit RMS; int16 full scale is 1
        warning('tx loop: peak |wtx| = %.2f > 1, scaling to int16 full scale', max(abs(wtx)));
        wtx = wtx / max(abs(wtx));
    end
    fprintf('tx loop: frame = %d samples @ %.1f MHz host rate (interp=%d), %d-QAM, Rs = %.2f MHz\n', ...
        frameLen, txState.fs/1e6, interp, txState.M, txState.Rs/1e6);
    fprintf('tx loop: PAPR %.1f dB - int16 peak scaling holds average power this far below full scale\n', ...
        20*log10(papr));

    %% Optional test offset: rotate the whole frame by a per-sample complex
    %% ramp, so the RX sees a carrier offset of exactly p.CFO Hz at baseband
    %% (unambiguous for the RX coarse estimator while |CFO| < fs/(13*nBarkerRep*sps)).
    %% Same wtx every burst -> every frame starts its ramp at phase 0, and the
    %% RX re-estimates the CFO per frame anyway.
    if p.CFO ~= 0
        n = (0:numel(wtx)-1)';
        wtx = wtx .* exp(1j*2*pi*p.CFO/txState.fs * n);
        fprintf('tx loop: injecting CFO = %+.1f Hz (%.4f cycles/sample at fs = %.1f MHz)\n', ...
            p.CFO, p.CFO/txState.fs, txState.fs/1e6);
    end

    if p.debug
        %% TX self-check: the exact frame about to be sent, through the full
        %% RX pipeline with no radio. If this does not sync and decode, the
        %% fault is in the frame, not the link.
        refBits = src();  refBits = refBits(:);
        [~, r] = rx(wtx, false, txState.M, txState.sps, txState.beta, txState.span, txState.fs, txState.pilotFreq, txState.nBarkerRep);
        if r.frameFound
            z = r.decoded;
            if txState.padMsg > 0
                z = z(1:end-txState.padMsg);   % strip the zero padding tx added in alignFrame
            end
            n = min(numel(z), numel(refBits));
            fprintf('tx self-check: sync score %.3f, CFO %+.2f Hz, decoded BER %.2e over %d bits\n', ...
                r.syncScore, r.freqOffset, mean(z(1:n) ~= refBits(1:n)), n);
        else
            fprintf('tx self-check: FAILED - the frame does not even sync offline (score %.3f)\n', ...
                r.syncScore);
        end
    end

    %% Init the SDRuTransmitter: course-example constructor + SamplesPerFrame
    txObj = comm.SDRuTransmitter( ...
        'Platform', 'N200/N210/USRP2', ...
        'IPAddress', p.IPAddress, ...
        'CenterFrequency', p.CenterFrequency, ...
        'EnableBurstMode', true, ...
        'NumFramesInBurst', 1, ...
        'InterpolationFactor', interp, ...
        'MasterClockRate', p.MasterClockRate, ...
        'TransportDataType', 'int16');
    cleanup = onCleanup(@() release(txObj));   % release the radio even on Ctrl+C

    %% Transmit loop: one step() call sends exactly one frame
    k = 0;
    tLoop = tic;
    while k < p.maxFrames
        tFrame = tic;
        step(txObj, wtx);
        sendTime = toc(tFrame);
        k = k + 1;
        if p.debug
            % txLog lands in the base workspace for post-hoc analysis, same
            % pattern as the RX loop's rxLog: frame #, wall clock, send time.
            txLog(k).frame = k;
            txLog(k).sentAt = datetime('now');
            txLog(k).sendTime = sendTime;
            txLog(k).frameLen = frameLen;
            assignin('base', 'txLog', txLog);
            fprintf('tx loop: sent frame %d (%d samples, send %.3f s, avg cycle %.3f s)\n', ...
                k, frameLen, sendTime, toc(tLoop)/k);
        end
        pause(0.1);   % gap between bursts so the RX can re-lock per frame
    end
    fprintf('tx loop: done, %d frames sent\n', k);
end

% Fold classic 'Name',value pairs into a defaults struct (field names matched
% case-insensitively); error on unknown names or a dangling name.

function s = nvPairs(s, args)
    fn = fieldnames(s);
    i = 1;
    while i <= numel(args)
        name = char(args{i});
        hit = find(strcmpi(name, fn), 1);
        if isempty(hit) || i == numel(args)
            error('nvPairs:unknownArg', 'Unknown or incomplete argument "%s".', name);
        end
        s.(fn{hit}) = args{i+1};
        i = i + 2;
    end
end
