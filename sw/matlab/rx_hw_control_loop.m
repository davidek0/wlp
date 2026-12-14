%% rx_hw_control_loop - RX side of the hardware link (run on the RX host).
%
% Constructs a comm.SDRuReceiver directly (course-example style), then loops:
% capture a frame -> rx() baseband processing -> compare the decoded bits
% against src(). Runs independently of tx_hw_control_loop on its own host:
% the frame length and sync parameters are derived locally from the same tx()
% pipeline, no TX hardware needed.
%
% Run from sw/matlab on the RX host, e.g.:
%   rx_hw_control_loop()
%   rx_hw_control_loop('M', 4, 'maxFrames', 100, 'debug', true)   % QPSK
% (options are classic 'Name',value pairs, parsed manually - arguments-block
%  name matching does not apply to pairs typed at the command window)
% M, nBarkerRep and the frame must match the TX host's exactly: both sides build the frame
% locally via tx(src(), ...) - same repo, same source call (src() or src_text()),
% same M (both banners print it at startup). A mismatch shows up as NO SYNC or a
% truncated capture, because SamplesPerFrame comes from the local frame length.
%
% Per frame it prints sync position, the total CFO estimate (pilot-seeded coarse +
% fine, Hz) and BER against the local reference bits. To test CFO correction over
% cable, start the TX with 'CFO', 10e3 - expect "CFO = +10000.0 Hz, BER = 0".
%
% Pilot tone: tx() adds a tone at txState.pilotFreq (default 1 MHz, outside the
% +-375 kHz signal band at fs = 5 MHz); it is the tallest peak in the positive
% half of the capture PSD, and rx() hunts it for the coarse CFO. Both loops pass
% txState.pilotFreq through automatically.
%
% HW notes: same as the TX side - MCR 100e6 fixed, burst mode = one frame per
% step(), int16 transport (scale by 2^15). SamplesPerFrame is set to the full
% tx frame length: a frame that does not fit is truncated by the radio and the
% tail of the bitstream is lost. Host rate = MCR/DecimationFactor = txState.fs.
% CenterFrequency: baseband (0) on both sides, like the course example's TX -
% MUST match the TX host exactly (see tx_hw_control_loop.m header note).

function rx_hw_control_loop(varargin)
    p = nvPairs(struct( ...
        'IPAddress',       '192.168.10.10', ...   % RX USRP
        'CenterFrequency', 1e6, ...                % Hz - baseband; MUST match the TX USRP
        'MasterClockRate', 100e6, ...            % Hz, N210 max over GbE
        'M',               16, ...                % QAM order: 16, or 4 (QPSK) for robustness
        'nBarkerRep',      2, ...                 % Barker-13 preamble repeats (EVEN); MUST match the TX host
        'maxFrames',       inf, ...              % inf = loop until Ctrl+C
        'debug',           true), varargin);

    tau = 0.26;

    %% Reference frame: run the tx pipeline locally (no hardware) to size the
    %% capture and to get the sync parameters (sps/beta/span) + padMsg.
    [wtxRef, txState] = tx(src(), 5e6, p.M, false, 1e6, 0.02, p.nBarkerRep);   % pilotFreq/pilotAmp = tx defaults
    frameLen = numel(wtxRef);
    decim = round(p.MasterClockRate / txState.fs);    % host rate = MCR/decim = txState.fs
    refBits = src();  refBits = refBits(:);
    fprintf('rx loop: expecting frames of %d samples @ %.1f MHz host rate (%d-QAM, decim=%d)\n', ...
        frameLen, txState.fs/1e6, p.M, decim);

    %% Init the SDRuReceiver sized to exactly one frame
    rxObj = comm.SDRuReceiver( ...
        'Platform', 'N200/N210/USRP2', ...
        'IPAddress', p.IPAddress, ...
        'CenterFrequency', p.CenterFrequency, ...
        'EnableBurstMode', true, ...
        'NumFramesInBurst', 1, ...,
        'DecimationFactor', decim, ...
        'SamplesPerFrame', frameLen, ...
        'MasterClockRate', p.MasterClockRate, ...
        'TransportDataType', 'int16');
    cleanup = onCleanup(@() release(rxObj));   % release the radio even on Ctrl+C

    %% Listen loop: one step() call captures exactly one frame
    k = 0;
    % k = 1;
    topScores = zeros(p.maxFrames);
    while k < p.maxFrames
        ys = double(step(rxObj)) / 2^15;   % int16 full scale is 2^15
        [zs, rxState] = rx(ys, p.debug, txState.M, txState.sps, txState.beta, txState.span, txState.fs, txState.pilotFreq, txState.nBarkerRep, tau);
        
        k = k + 1;
        %%%
        rxLog(k).ys = ys;
        rxLog(k).rxState = rxState;
        rxLog(k).zs = zs;
        assignin('base', "rxLog", rxLog);
        assignin('base', 'txState', txState);
        assignin('base', 'refBits', refBits);
        assignin('base', 'wtxRef', wtxRef)
        %%%
        if ~rxState.frameFound
            fprintf('rx loop: frame %d, NO SYNC (score %.3f < %.2f, %d samples)\n', ...
                k, rxState.syncScore, rxState.syncThresh, numel(ys));
            topScores(k) = rxState.syncScore;
            continue;
        end
        zs = zs(:);
        if txState.padMsg > 0
            zs = zs(1:end-txState.padMsg);   % strip the zero padding tx added in alignFrame
        end
        n = min(numel(zs), numel(refBits));
        ber = mean(zs(1:n) ~= refBits(1:n));
        fprintf('rx loop: frame %d, sync @ sample %d, CFO = %+.1f Hz, decoded %d bits, BER = %.3e\n', ...
            k, rxState.frameStart, rxState.freqOffset, numel(zs), ber);
    end
    fprintf('rx loop: done, %d frames received\n', k);
    sortedScores = sort(topScores, 'descend');
    fprintf('top scores: %s\n', strjoin(num2str(sortedScores), ' '));   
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
