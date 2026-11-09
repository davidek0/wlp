%% D.E
% Requires `mpminstall lempel_ziv_encoding`
% Not used for images (JPEG automatically source encoded)

function [xs, codeBook] = source_enc(msg, n, k)
    arguments
        msg;
        n = 15;
        k = 11;
    end
    %% Run Huffman encoding on bitstream
    % Lempel-Ziv for dict buildup
    
    strInput = strrep(mat2str(msg), ' ', '');
    codeBook = cellstr(['0';'1']);

    [value, codeBook, ~, ~] = lempelzivEnc(strInput, codeBook);

    %% Channel coding (Hamming n k)
    % Apply channel coding to the encoded bitstream
    encodedBits = value(:).';
    xs = encode(encodedBits, n, k);
end