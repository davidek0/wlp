function txBitsPadded = src2()

    numBytes = 18;

    rng(34);

    txBytes = randi([0 255], numBytes, 1, 'uint8');

    txBits = reshape(int2bit(txBytes, 8, true)', [], 1);

    padLength = mod(144 - mod(length(txBits), 144), 144);
    txBitsPadded = [txBits; zeros(padLength, 1)];

    save("txBitsPadded.mat", "txBitsPadded");

end