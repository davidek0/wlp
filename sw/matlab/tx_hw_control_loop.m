%% tx_hw_control_loop - TX side of the hardware link (run on the TX host).
%
% Builds one baseband frame with tx() (same pipeline as main.m, no channel),
% constructs a comm.SDRuTransmitter directly (course-example style), then loops
% transmitting the frame until maxFrames is reached (default: forever, Ctrl+C).
% The RX side runs separately on its own host: rx_hw_control_loop.m.
%
% Run from sw/matlab on the TX host, e.g.:
%   tx_hw_control_loop()
%   tx_hw_control_loop('M', 4, 'maxFrames', 100, 'debug', true)   % QPSK
% (options are classic 'Name',value pairs, parsed manually - arguments-block
%  name matching does not apply to pairs typed at the command window)
% M must match the RX host's M exactly (both sides print it at startup).
%
% HW interaction follows the course example (course-material/Tx_Rx_Example.m):
%  - MasterClockRate 100e6 is fixed by the N210 over GbE ("do not change").
%  - EnableBurstMode + NumFramesInBurst=1: one step() call sends one frame.
%  - TransportDataType 'int16': keep |frame| <= 1 (full scale).
% Three deviations, forced by our link (not by the radio):
%  - SamplesPerFrame = numel(wtx): step() rejects any other frame length
%    (this is what used to lose the bitstream).
%  - InterpolationFactor = MCR/fs: the host rate must equal txState.fs
%    (10 MHz), the rate the waveform was pulse-shaped for.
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
        'maxFrames',       inf, ...              % inf = loop until Ctrl+C
        'debug',           true), varargin);

    %% Build the baseband frame: src -> Hamming(15,11) -> M-QAM -> Barker -> RRC
    [wtx, txState] = tx(src(), 10e6, p.M, p.debug);
    wtx = wtx(:);
    frameLen = numel(wtx);
    interp = round(p.MasterClockRate / txState.fs);   % host rate = MCR/interp = txState.fs
    if max(abs(wtx)) > 1   % RRC-shaped QAM peaks above unit RMS; int16 full scale is 1
        warning('tx loop: peak |wtx| = %.2f > 1, scaling to int16 full scale', max(abs(wtx)));
        wtx = wtx / max(abs(wtx));
    end
    fprintf('tx loop: frame = %d samples @ %.1f MHz host rate (interp=%d), %d-QAM, Rs = %.2f MHz\n', ...
        frameLen, txState.fs/1e6, interp, p.M, txState.Rs/1e6);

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
    while k < p.maxFrames
        step(txObj, wtx);
        k = k + 1;
        if p.debug
            fprintf('tx loop: sent frame %d (%d samples)\n', k, frameLen);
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
