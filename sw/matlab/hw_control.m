%% Send messages to HW through functions

%% USRP

function rx = start_usrp_rx(Platform,IPAddress,CenterFrequency, ...
        EnableBurstMode,NumFramesInBurst,DecimationFactor, ...
        SamplesPerFrame,MasterClockRate,TransportDataType)

    arguments
        Platform = 'N200/N210/USRP2'
        IPAddress = '192.168.10.5'
        CenterFrequency = 1000
        EnableBurstMode = 1
        NumFramesInBurst = 1
        DecimationFactor = Decimation_Factor
        SamplesPerFrame = N
        MasterClockRate = MasterClock_Rate
        TransportDataType = 'int16'
    end

    rx = comm.SDRuReceiver(...
        'Platform',Platform,...
        'IPAddress',IPAddress,...
        'CenterFrequency',CenterFrequency,...
        'EnableBurstMode',EnableBurstMode,...
        'NumFramesInBurst',NumFramesInBurst,...
        'DecimationFactor',DecimationFactor,...
        'SamplesPerFrame',SamplesPerFrame,...
        'MasterClockRate',MasterClockRate,...
        'TransportDataType',TransportDataType);

    currentTime = 0;
    for k=1:200 % a loop 
      tx(s_tx)
      % Start the Rx
      [rx_data] = step(rx);
      rx_data=double(rx_data)/(2^16);
      [rx_dsb,f]=periodogram(rx_data,hamming(length(rx_data)),NFFT,fs,'centered');
      rx_dsb=10*log10(RBW*rx_dsb)+15;% In dBm
      figure(1);subplot(2,1,1);plot(time,real(rx_data),'r',time,imag(rx_data),'b');%ylim([-1 1]);grid;ylabel('V');hold on;
      figure(1);subplot(2,1,2);plot(f, rx_dsb);ylim([-120 10]);grid;ylabel('dBm');
     
      currentTime=currentTime+frame_time;
  end

end


function tx = start_usrp_tx(Platform,IPAddress,CenterFrequency, ...
        EnableBurstMode,NumFramesInBurst,InterpolationFactor, ...
        MasterClockRate,TransportDataType)

    arguments
        Platform = 'N200/N210/USRP2'
        IPAddress = '192.168.10.6'
        CenterFrequency = 0
        EnableBurstMode = 1
        NumFramesInBurst = 1
        InterpolationFactor = Interp_Factor
        MasterClockRate = MasterClock_Rate
        TransportDataType = 'int16'
    end

    tx = comm.SDRuTransmitter(...
        'Platform',Platform,...
        'IPAddress',IPAddress,...
        'CenterFrequency',CenterFrequency,...
        'EnableBurstMode',EnableBurstMode,...
        'NumFramesInBurst',NumFramesInBurst,...
        'InterpolationFactor',InterpolationFactor,...
        'MasterClockRate',MasterClockRate,...
        'TransportDataType',TransportDataType);
end
