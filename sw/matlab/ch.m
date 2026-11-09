%% D.E.
function [ys, pathGains, channelInfo] = ch(xs)
    ricianChannel = comm.RicianChannel( ...
        'SampleRate', 1e7, ... ...
        'PathDelays', 0, ... ...              % single path: flat, no multipath
        'AveragePathGains', 1, ...
        'KFactor', 1e6, ... ...               % pure LOS: scattered component power -> 0
        'MaximumDopplerShift', 0, ... ...      % standing still: gain is constant, not time-varying
        'NormalizePathGains', true, ... ...    % average gain power = 1 (0 dB)
        'PathGainsOutputPort', true);
    [ys, pathGains] = ricianChannel(xs);
    channelInfo = info(ricianChannel);
end