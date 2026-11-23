% hw_control - steer the lab equipment (USRPs + oscilloscope) from MATLAB.
%
% Everything in this file is a function definition: nothing executes when the
% file is loaded. Call the functions from main.m or the command window.
%
% Requirements:
%   * Communications Toolbox Support Package for USRP Radio  -> comm.SDRu* objects
%   * Instrument Control Toolbox + a VISA implementation (NI-VISA or the
%     vendor's)                                                -> visadev() for the scope
%
% Usage: hw_control('<command>', ...) dispatches to the local functions below
% (a function file only exposes its primary function, so everything is reached
% through hw_control, same pattern as viz.m):
%   hw_control('usrp_rx',  'IPAddress','192.168.10.5', ...)   -> RX USRP object
%   hw_control('usrp_tx',  'IPAddress','192.168.10.6', ...)   -> TX USRP object
%   hw_control('tx_frame', txObj, frame)                      -> send one frame
%   hw_control('rx_frame', rxObj)                             -> one frame, scaled
%   hw_control('rx_burst', rxObj, nFrames)                    -> cell array
%   hw_control('scope_connect', resource)                     -> visadev object
%   hw_control('scope_setup', scope, opts)                    -> configure scope
%   hw_control('scope_single', scope)                         -> arm 1 acquisition
%   hw_control('scope_read', scope, channel)                  -> [t, y]
%   hw_control('scope_measure', scope, 'VPP', channel)        -> value
%   hw_control('scope_disconnect', scope)
%
% Typical session (see the commented example at the bottom):
%   txObj = hw_control('usrp_tx', 'IPAddress','192.168.10.6');
%   rxObj = hw_control('usrp_rx', 'IPAddress','192.168.10.5');
%   hw_control('tx_frame', txObj, txSignal);      % send one baseband frame
%   frame = hw_control('rx_frame', rxObj);        % receive one frame
%   scope = hw_control('scope_connect', 'USB0::...::INSTR');
%   hw_control('scope_setup', scope, struct('timebase',1e-6,'trigLevel',0.5,'channel',1));
%   hw_control('scope_single', scope);
%   [t, y] = hw_control('scope_read', scope, 1);

function varargout = hw_control(cmd, varargin)
    if nargin < 1 || isempty(cmd)
        help(mfilename('fullpath'));
        return;
    end
    switch lower(char(cmd))
        case 'usrp_rx',          [varargout{1:nargout}] = start_usrp_rx(varargin{:});
        case 'usrp_tx',          [varargout{1:nargout}] = start_usrp_tx(varargin{:});
        case 'tx_frame',         hw_tx_frame(varargin{:});
        case 'rx_frame',         [varargout{1:nargout}] = hw_rx_frame(varargin{:});
        case 'rx_burst',         [varargout{1:nargout}] = hw_rx_burst(varargin{:});
        case 'scope_connect',    [varargout{1:nargout}] = scope_connect(varargin{:});
        case 'scope_setup',      scope_setup(varargin{:});
        case 'scope_single',     scope_single(varargin{:});
        case 'scope_read',       [varargout{1:nargout}] = scope_read(varargin{:});
        case 'scope_measure',    [varargout{1:nargout}] = scope_measure(varargin{:});
        case 'scope_disconnect', scope_disconnect(varargin{:});
        otherwise
            error('hw_control:unknownCmd', ...
                ['Unknown command "%s". Try: usrp_rx, usrp_tx, tx_frame, rx_frame, ', ...
                 'rx_burst, scope_connect, scope_setup, scope_single, scope_read, ', ...
                 'scope_measure, scope_disconnect.'], cmd);
    end
end

% ============================ USRP =====================================
%
% The USRP (NI Ettus N200/N210) is a network-attached SDR: it samples at its
% master clock rate (MCR) and streams decimated/interpolated samples to the
% host PC over Ethernet. In MATLAB this is wrapped by comm.SDRuReceiver /
% comm.SDRuTransmitter objects:
%
%   * step(rxObj)        - receive ONE frame of SamplesPerFrame complex samples
%                          (blocks until the USRP has delivered it).
%   * step(txObj, frame) - transmit ONE frame; numel(frame) must equal
%                          SamplesPerFrame (set EnableBurstMode=false for a
%                          continuous stream instead).
%   * Host sample rate   = MasterClockRate / DecimationFactor (RX)
%                        = MasterClockRate / InterpolationFactor (TX),
%     so pick DecimationFactor so that this equals the sample rate your
%     baseband (tx.m / rx.m) was designed for (symbol rate * sps).
%   * TransportDataType 'int16' means samples arrive as int16 in [-2^15, 2^15);
%     scale to volts with double(frame)/2^15 (NOT 2^16 - that was a bug in the
%     old code, it just halves the amplitude).
%   * IPAddress is the USRP's own address (default 192.168.10.2); the two USRPs
%     in the TA setup were given .5 (RX) and .6 (TX). Your PC's Ethernet adapter
%     must be on the same subnet, e.g. 192.168.10.1, netmask 255.255.255.0.
%   * CenterFrequency is in Hz (the TA left 1000 / 0 as placeholders - set the
%     actual carrier, e.g. 2.4e9, and make TX and RX match).
%   * Useful extra properties you can set at creation or later via dot syntax:
%     'Gain' (dB, TX), 'BWTunnel'... see doc comm.SDRuTransmitter.

function rx = start_usrp_rx(Platform, IPAddress, CenterFrequency, ...
        EnableBurstMode, NumFramesInBurst, DecimationFactor, ...
        SamplesPerFrame, MasterClockRate, TransportDataType)

    arguments
        Platform = 'N200/N210/USRP2'
        IPAddress = '192.168.10.10'
        CenterFrequency = 2.4e9        % Hz - set the real carrier, not 1000
        EnableBurstMode = true
        NumFramesInBurst = 1
        DecimationFactor = 8           % host rate = MCR/8 (match tx.m's sps*spsym)
        SamplesPerFrame = 4096         % samples per step() call
        MasterClockRate = 100e6        % Hz, N210 max over GbE
        TransportDataType = 'int16'
    end

    rx = comm.SDRuReceiver(...
        'Platform', Platform, ...
        'IPAddress', IPAddress, ...
        'CenterFrequency', CenterFrequency, ...
        'EnableBurstMode', EnableBurstMode, ...
        'NumFramesInBurst', NumFramesInBurst, ...
        'DecimationFactor', DecimationFactor, ...
        'SamplesPerFrame', SamplesPerFrame, ...     % Number of samples per frame of the output signal, specified as a positive integer. A 16-bit I/Q sample requires 4 bytes
        'MasterClockRate', MasterClockRate, ...
        'TransportDataType', TransportDataType);    % The default transport data type assigns the first 16 bits to the in-phase (I) component and the remaining16 bits to the quadrature (Q) component, resulting in 32 bits for each complex sample of transport data.
end

%{
Object Functions
To use an object function, specify the System object as the first input argument. For example, to release system resources of a System object named obj, use this syntax:

release(obj)

Specific to comm.SDRuReceiver:
info	- Current USRP radio settings
gpsLockedStatus	- Lock status of GPSDO to GPS constellation
referenceLockedStatus	- Lock status of USRP radio to 10 MHz clock signal
capture -	Capture RF data using SDRu receiver
getRadioTime -	Get current USRP radio time

Common to All System Objects
step -	Run System object algorithm
release -	Release resources and allow changes to System object property values and input characteristics
reset -	Reset internal states of System object
%}


function tx = start_usrp_tx(Platform, IPAddress, CenterFrequency, ...
        EnableBurstMode, NumFramesInBurst, InterpolationFactor, ...
        MasterClockRate, TransportDataType)

    arguments
        Platform = 'N200/N210/USRP2'
        IPAddress = '192.168.10.12'
        CenterFrequency = 2.4e9         % Hz - must match the RX USRP
        EnableBurstMode = true
        NumFramesInBurst = 1
        InterpolationFactor = 8         % host rate = MCR/8; Even integer from 4 to 128 is OK.
        MasterClockRate = 100e6
        TransportDataType = 'int16'     % The default transport data type assigns the first 16 bits to the in-phase (I) component and the remaining 16 bits to the quadrature (Q) component, resulting in 32 bits for each complex sample of transport data.
    end

    tx = comm.SDRuTransmitter(...
        'Platform', Platform, ...
        'IPAddress', IPAddress, ...
        'CenterFrequency', CenterFrequency, ...
        'EnableBurstMode', EnableBurstMode, ...
        'NumFramesInBurst', NumFramesInBurst, ...
        'InterpolationFactor', InterpolationFactor, ...
        'MasterClockRate', MasterClockRate, ...
        'TransportDataType', TransportDataType);
end

% Send one baseband frame. `frame` must be a complex column vector whose length
% equals the transmitter's SamplesPerFrame, and its power should be <= 1
% (int16 full scale). Our tx.m output xs is exactly such a frame.

function hw_tx_frame(txObj, frame)
    frame = frame(:);
    % if numel(frame) ~= txObj.SamplesPerFrame
    %     error('hw_control:frameSize', ...
    %         'frame has %d samples but the USRP expects SamplesPerFrame = %d', ...
    %         numel(frame), txObj.SamplesPerFrame);
    % end
    if max(abs(frame)) > 1
        warning('hw_control:clipping', 'frame amplitude exceeds int16 full scale, clipping');
        frame = frame / max(abs(frame));
    end
    step(txObj, frame);
end

% Receive one frame (raw int16) and scale to roughly +/-1.

function frame = hw_rx_frame(rxObj)
    frame = double(step(rxObj)) / 2^15;   % int16 full scale is 2^15
end

% Receive nFrames consecutive frames, returned as a cell array.

function frames = hw_rx_burst(rxObj, nFrames)
    if nargin < 2, nFrames = 1; end
    frames = cell(nFrames, 1);
    for k = 1:nFrames
        frames{k} = hw_rx_frame(rxObj);
    end
end

% ========================= Oscilloscope =================================
%
% Modern scopes (Tektronix MSO/DPO, Keysight/Agilent InfiniiVision, Rigol,
% Rohde & Schwarz...) all speak SCPI over VISA. MATLAB reaches them through a
% visadev object (Instrument Control Toolbox). Find the resource string with
%   visadevlist   % e.g. 'USB0::0x0699::0x0368::C020000::INSTR',
%                 %      'TCPIP0::192.168.1.20::inst0::INSTR', 'GPIB0::7::INSTR'
%
% The commands below use the standard SCPI tree, so they work on essentially
% all of them (minor vendor differences are noted inline):
%   :TIMebase:SCALe / :RANGe     - horizontal resolution ("time per div")
%   :CHANnel<n>:SCALe/:OFFSet/:BWLimit - vertical resolution + bandwidth limit
%   :TRIGger:EDGe:...            - trigger source / level / slope
%   :ACQuire:MODE/:POINts/:SRATe - acquisition mode, record length, sample rate
%   :WAVeform:...                - transfer a captured waveform to MATLAB
%   :MEASure:...                 - built-in measurements (Vpp, freq, ...)

% Connect and identify the scope.

function scope = scope_connect(resource)
    scope = visadev(resource);   % recent ICT releases connect in the constructor; on older ones add fopen(scope) here
    fprintf('Connected to: %s\n', strtrim(writeread(scope, '*IDN?')));
end

% One-shot configuration. opts is a struct; every field is optional:
%   timebase  : seconds/div          (horizontal resolution, e.g. 1e-6 = 1 us/div)
%   timeRange : total seconds across the screen (10 divs typical)
%   channel   : input channel number (default 1)
%   vScale    : volts/div            (vertical resolution)
%   vOffset   : vertical offset in volts
%   bwLimit   : bandwidth limit in Hz (e.g. 20e6) or 'OFF'
%   probe     : probe attenuation (e.g. 10 for a x10 probe)
%   trigSource: 'CH1', 'CH2', 'EXT', 'LINE' ...
%   trigLevel : trigger level in volts
%   trigSlope : 'POSitive' or 'NEGative'
%   acqMode   : 'SAMple', 'AVERage', 'PEAK', 'HRESolution'
%   acqPoints : record length in points
%   acqAvg    : number of averages when acqMode = 'AVERage'
% Example:
%   scope_setup(scope, struct('timebase', 2e-6, 'vScale', 0.5, ...
%       'trigSource', 'CH1', 'trigLevel', 0.25, 'trigSlope', 'POSitive', ...
%       'acqMode', 'AVERage', 'acqAvg', 16, 'bwLimit', 20e6));

function scope_setup(scope, opts)
    arguments
        scope
        opts = struct()
    end
    ch = sprintf('CH%d', getOr(opts, 'channel', 1));

    if isfield(opts, 'timebase'),  writeline(scope, sprintf(':TIMebase:SCALe %.6g', opts.timebase)); end
    if isfield(opts, 'timeRange'), writeline(scope, sprintf(':TIMebase:RANGe %.6g', opts.timeRange)); end
    if isfield(opts, 'vScale'),    writeline(scope, sprintf(':%s:SCALe %.6g', ch, opts.vScale)); end
    if isfield(opts, 'vOffset'),   writeline(scope, sprintf(':%s:OFFSet %.6g', ch, opts.vOffset)); end
    if isfield(opts, 'bwLimit'),   writeline(scope, sprintf(':%s:BWLimit %s', ch, num2str(opts.bwLimit))); end
    if isfield(opts, 'probe'),     writeline(scope, sprintf(':%s:PROBe %.6g', ch, opts.probe)); end

    if isfield(opts, 'trigSource'), writeline(scope, sprintf(':TRIGger:EDGe:SOURce %s', opts.trigSource)); end
    if isfield(opts, 'trigLevel'),  writeline(scope, sprintf(':TRIGger:EDGe:LEVel %.6g', opts.trigLevel)); end
    if isfield(opts, 'trigSlope'),  writeline(scope, sprintf(':TRIGger:EDGe:SLOPe %s', opts.trigSlope)); end

    if isfield(opts, 'acqMode'),   writeline(scope, sprintf(':ACQuire:MODE %s', opts.acqMode)); end
    if isfield(opts, 'acqPoints'), writeline(scope, sprintf(':ACQuire:POINts %d', opts.acqPoints)); end
    if isfield(opts, 'acqAvg'),    writeline(scope, sprintf(':ACQuire:COUNt %d', opts.acqAvg)); end

    % make sure the channel is on and the scope is running
    writeline(scope, sprintf(':%s:DISPlay ON', ch));
    writeline(scope, ':RUN');
end

% Arm a single acquisition and block until the scope reports it is done.

function scope_single(scope, timeoutS)
    if nargin < 2, timeoutS = 10; end
    writeline(scope, ':SINGle');
    t0 = tic;
    while strtrim(writeread(scope, ':BUSY?')) ~= "0"
        if toc(t0) > timeoutS
            warning('hw_control:scopeTimeout', 'scope did not finish the acquisition in %.1f s', timeoutS);
            return;
        end
        pause(0.05);
    end
end

% Read one waveform from `channel` as scaled [t, y] vectors (seconds, volts).
% Uses :WAVeform:PREamble? to get the scaling factors, so the returned axes
% are correct regardless of the scope's current timebase/volts settings.

function [t, y] = scope_read(scope, channel)
    if nargin < 2, channel = 1; end
    ch = sprintf('CH%d', channel);
    writeline(scope, [':WAVeform:SOURce ' ch]);
    writeline(scope, ':WAVeform:FORMat BYTE');        % 1 signed byte per point
    pre = strrep(writeread(scope, ':WAVeform:PREamble?'), ',', ' ');
    p = sscanf(pre, '%f')';                           % format,type,points,count,xincr,xorigin,xref,yincr,yorigin,yref
    raw = readbinblock(scope, ':WAVeform:DATA?', 'int8');
    y = (double(raw) - p(10)) * p(8) + p(9);          % (byte - yref)*yincr + yorigin
    t = ((0:p(3)-1)' - p(7)) * p(5) + p(6);           % (index - xref)*xincr + xorigin
end

% Ask the scope for a built-in measurement, e.g. 'VPP', 'FREQuency', 'MEAN'.

function val = scope_measure(scope, meas, channel)
    if nargin < 3, channel = 1; end
    val = str2double(writeread(scope, sprintf(':MEASure:%s? CH%d', upper(meas), channel)));
end

% Disconnect cleanly.

function scope_disconnect(scope)
    try
        disconnect(scope);       % modern ICT
    catch
        fclose(scope);           % older releases
    end
    delete(scope);
end

function v = getOr(s, field, default)
    if isfield(s, field) && ~isempty(s.(field)), v = s.(field); else, v = default; end
end

% ========================= Example session ==============================
%
% % --- USRP loopback: send our tx waveform, capture it on the RX USRP ---
% [txw, txState] = tx();                       % baseband frame from the link
% txObj = hw_control('usrp_tx', 'IPAddress','192.168.10.6','CenterFrequency',2.4e9, ...
%                    'InterpolationFactor', txState.sps, 'SamplesPerFrame', numel(txw));
% rxObj = hw_control('usrp_rx', 'IPAddress','192.168.10.5','CenterFrequency',2.4e9, ...
%                    'DecimationFactor',   txState.sps, 'SamplesPerFrame', numel(txw));
% hw_control('tx_frame', txObj, txw);
% ys = hw_control('rx_frame', rxObj);          % feed this into rx(ys, ...) instead of ch()
% [zs, rxState] = rx(ys, false);
%
% % --- Scope: capture the USRP's TX output with proper resolution/trigger ---
% scope = hw_control('scope_connect', 'USB0::0x0699::0x0368::C000000::INSTR');  % from visadevlist
% hw_control('scope_setup', scope, struct('timebase', 1e-6, 'vScale', 0.2, 'bwLimit', 20e6, ...
%     'trigSource','CH1', 'trigLevel', 0.5, 'trigSlope','POSitive', ...
%     'acqMode','AVERage', 'acqAvg', 32));
% hw_control('scope_single', scope);
% [t, y] = hw_control('scope_read', scope, 1);
% figure; plot(t*1e6, y); xlabel('us'); ylabel('V'); grid on;
% fprintf('Vpp = %.3f V, freq = %.3f MHz\n', hw_control('scope_measure', scope,'VPP'), ...
%     hw_control('scope_measure', scope,'FREQuency')/1e6);
% hw_control('scope_disconnect', scope);
