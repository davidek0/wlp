%% D.E.
function [ys, pathGains, channelInfo] = ch(xs, SNRdB, sps)
    arguments
        xs
        SNRdB = 20      % Es/N0 in dB; use inf for the old noiseless behavior
        sps = 8         % samples per symbol in xs (must match tx)
    end
    ricianChannel = comm.RicianChannel( ...
        'SampleRate', 1e7, ... ...
        'PathDelays', 0, ... ...              % single path: flat, no multipath
        'AveragePathGains', 1, ...
        'KFactor', 1e6, ... ...               % pure LOS: scattered component power -> 0
        'MaximumDopplerShift', 0, ... ...      % standing still: gain is constant, not time-varying
        'NormalizePathGains', true, ... ...    % average gain power = 1 (0 dB)
        'PathGainsOutputPort', true);
    [ys, pathGains] = ricianChannel(xs);

    %% AWGN at the receiver: complex Gaussian noise, E[|n|^2] = N0 = Es/SNR,
    %% split evenly over I and Q -> variance N0/2 per real dimension.
    if isfinite(SNRdB)
        Es = mean(abs(ys).^2) * sps;          % energy per symbol of the received waveform
        N0 = Es / 10^(SNRdB/10);
        ys = ys + sqrt(N0/2) * (randn(size(ys)) + 1j*randn(size(ys)));
    end

    channelInfo = info(ricianChannel);
    channelInfo.SNRdB = SNRdB;
end
