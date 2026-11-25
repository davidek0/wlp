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
%   rx_hw_control_loop('CenterFrequency', 0, 'maxFrames', 100, 'debug', true)
% (options are classic 'Name',value pairs, parsed manually - arguments-block
%  name matching does not apply to pairs typed at the command window)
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
        'CenterFrequency', 0, ...                % Hz - baseband; MUST match the TX USRP
        'MasterClockRate', 100e6, ...            % Hz, N210 max over GbE
        'maxFrames',       inf, ...              % inf = loop until Ctrl+C
        'debug',           true), varargin);

    %% Reference frame: run the tx pipeline locally (no hardware) to size the
    %% capture and to get the sync parameters (sps/beta/span) + padMsg.
    [wtxRef, txState] = tx(src(), 10e6, 16, false);
    frameLen = numel(wtxRef);
    decim = round(p.MasterClockRate / txState.fs);    % host rate = MCR/decim = txState.fs
    refBits = src();  refBits = refBits(:);
    fprintf('rx loop: expecting frames of %d samples @ %.1f MHz host rate (decim=%d)\n', ...
        frameLen, txState.fs/1e6, decim);

    %% Init the SDRuReceiver sized to exactly one frame
    rxObj = comm.SDRuReceiver( ...
        'Platform', 'N200/N210/USRP2', ...
        'IPAddress', p.IPAddress, ...
        'CenterFrequency', p.CenterFrequency, ...
        'EnableBurstMode', true, ...
        'NumFramesInBurst', 1, ...
        'DecimationFactor', decim, ...
        'SamplesPerFrame', frameLen, ...
        'MasterClockRate', p.MasterClockRate, ...
        'TransportDataType', 'int16');
    cleanup = onCleanup(@() release(rxObj));   % release the radio even on Ctrl+C

    %% Listen loop: one step() call captures exactly one frame
    k = 0;
    % k = 1;
    while k < p.maxFrames
        ys = double(step(rxObj)) / 2^15;   % int16 full scale is 2^15
        [zs, rxState] = rx(ys, p.debug, 16, txState.sps, txState.beta, txState.span, txState.fs);
        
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
            fprintf('rx loop: frame %d, NO SYNC (frame too short: %d samples)\n', k, numel(ys));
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

    function rx_hw_control_loop(varargin)
        p = nvPairs(struct( ...
            'IPAddress',       '192.168.10.10', ...
            'CenterFrequency', 0, ...
            'MasterClockRate', 100e6, ...
            'maxFrames',       inf, ...
            'debug',           true), varargin);

        %% Reference frame: run the tx pipeline locally (no hardware) to size the
        %% capture and to get the sync parameters (sps/beta/span) + padMsg.
        [wtxRef, txState] = tx(src(), 10e6, 16, false);
        frameLen = numel(wtxRef);
        decim = round(p.MasterClockRate / txState.fs);
        refBits = src();
        refBits = refBits(:);

        txSymbols = [];
        if isstruct(txState) && isfield(txState, 'txSymbols')
            txSymbols = txState.txSymbols;
        end

        lastDecodedBits = [];
        lastRxSymbols = [];
        lastRxState = struct();

        fprintf('rx loop: expecting frames of %d samples @ %.1f MHz host rate (decim=%d)\n', ...
            frameLen, txState.fs/1e6, decim);

        %% Init the SDRuReceiver sized to exactly one frame
        rxObj = comm.SDRuReceiver( ...
            'Platform', 'N200/N210/USRP2', ...
            'IPAddress', p.IPAddress, ...
            'CenterFrequency', p.CenterFrequency, ...
            'EnableBurstMode', true, ...
            'NumFramesInBurst', 1, ...
            'DecimationFactor', decim, ...
            'SamplesPerFrame', frameLen, ...
            'MasterClockRate', p.MasterClockRate, ...
            'TransportDataType', 'int16');
        cleanup = onCleanup(@() release(rxObj));

        %% Listen loop: one step() call captures exactly one frame
        k = 0;
        while k < p.maxFrames
            ys = double(step(rxObj)) / 2^15;
            [zs, rxState] = rx(ys, p.debug, 16, txState.sps, txState.beta, txState.span, txState.fs);
            k = k + 1;

            if ~rxState.frameFound
                fprintf('rx loop: frame %d, NO SYNC (frame too short: %d samples)\n', k, numel(ys));
                continue;
            end

            zs = zs(:);
            if txState.padMsg > 0
                zs = zs(1:end-txState.padMsg);
            end

            lastDecodedBits = zs;
            lastRxState = rxState;
            if isfield(rxState, 'symsEq')
                lastRxSymbols = rxState.symsEq;
            else
                lastRxSymbols = [];
            end

            n = min(numel(zs), numel(refBits));
            ber = mean(zs(1:n) ~= refBits(1:n));
            fprintf('rx loop: frame %d, sync @ sample %d, CFO = %+.1f Hz, decoded %d bits, BER = %.3e\n', ...
                k, rxState.frameStart, rxState.freqOffset, numel(zs), ber);
        end

        fprintf('rx loop: done, %d frames received\n', k);

        if ~isempty(lastDecodedBits)
            viz(txSymbols, lastRxSymbols, refBits, lastDecodedBits, txState, [], lastRxState);
        end
    end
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
