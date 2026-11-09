%% D.E.
function tx = tx(msg)

    tx = 0;
end

%% Bits to symbols, 16-QAM

function xmap = symbolmapping(k, M, msg)
    arguments
        k = 4;
        M = 2^k;
        msg = int2bit([0:M-1]',k,false); % Default placeholder for msg...
        
    end

    % Source: https://se.mathworks.com/help/comm/ug/symbol-mapping-examples.html
    y = int2bit(msg, k,false);
    symorder = "gray";
    xmap = qammod(y,M,symorder, ...
        InputType="bit", ...
        PlotConstellation=true);

end

%% Encoding, error correction, Barker preamble construction


%% Up-sample, RRC pulse shaping


%% Digital filtering


%% Communicate with the USRP, hw_control.m func calls

