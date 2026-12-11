%% src_text - random ASCII text as a bit stream, for short debug frames.
%
% Drop-in replacement for src() when debugging: an image frame is ~800k
% samples (~80k symbols), which buries the eye diagram in traces. This
% returns ~600 bits instead: 75 chars * 8 bits -> alignFrame pads to 616
% -> Hamming(15,11) -> 840 coded bits -> 210 16-QAM symbols -> ~2100 samples
% at sps=10, i.e. an eye diagram with a couple hundred traces.
%
% Usage (same interface as src(), returns a double column of bits):
%   bits = src_text();            % 600 bits of random printable ASCII
%   bits = src_text(100);         % 800 bits
%   rng(0); bits = src_text();    % reproducible frame
%   sourceData = src_text();      % in main.m / the hw loops, instead of src()
% Recover the text from the bits:
%   char(bi2de(reshape(bits, 8, [])', 'left-msb'))

function bits = src_text(nChars)
    arguments
        nChars = 75;   % default 75 chars * 8 bits = 600 bits
    end
    chars = char(randi([32 126], 1, nChars));            % printable ASCII
    bits  = reshape(int2bit(uint8(chars), 8, true)', [], 1);  % msb-first per char, like src()
    bits  = double(bits);                               % column, same type src() hands tx()
end
