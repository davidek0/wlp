addpath('.');
rng(7);
bits = src();                    % ground-truth bits
bits = bits(:);
[txw, ~] = tx();                 % upsampled, RRC-shaped waveform
txw = txw(:);
sps = 8; beta = 0.35; span = 8;
h = rcosdesign(beta, span, sps); h = h(:);
bobj = comm.BarkerCode(Length=13, SamplesPerFrame=26); b = bobj(); b = b(:);
nP = numel(b);
p = conv(upsample(b, sps), h) * sqrt(sps); p = p(:);   % preshaped preamble, as tx sends it

Es = mean(abs(txw).^2) * sps;    % energy per symbol at tx output
fprintf('Es per symbol = %.2f, payload symbols = %d\n', Es, (numel(txw)-span*sps)/sps);

% sanity: tx bit2int / rx int2bit roundtrip
cw = encode(bits(:), 15, 11);
pad = mod(-numel(cw), 4); if pad ~= 0, cw = [cw; zeros(pad, 1)]; end
sym0 = bit2int(reshape(cw, 4, []), 4, true); sym0 = sym0(:);
rt = reshape(int2bit(sym0, 4, true), [], 1);
fprintf('bit2int/int2bit roundtrip errors: %d\n', sum(rt(1:numel(cw)) ~= cw));

function ber = berOf(bt, bits)
    nb = floor(numel(bt)/60)*60; bt = bt(1:nb);
    z = decode(bt, 15, 11);
    n = min(numel(z), numel(bits));
    ber = mean(z(1:n) ~= bits(1:n));
end

SNRdB = 8:2:28;
berA = zeros(size(SNRdB)); berB = zeros(size(SNRdB));
for i = 1:numel(SNRdB)
    SNR = 10^(SNRdB(i)/10);
    sigma2 = Es / (2*SNR);       % complex AWGN per sample, N0 = 2*sigma2
    ys = txw + sqrt(sigma2)*(randn(size(txw)) + 1i*randn(size(txw)));
    ys = ys(:);

    % ---- Approach A: plain decimation, then old symbol-rate rx logic ----
    yd = ys(1:sps:end);
    c = conv(yd, conj(flip(b(:))), 'valid');
    [~, i0] = max(abs(c));                       % 'valid' index = window start
    yA = yd(i0+nP:end);
    gA = (b' * yd(i0:i0+nP-1)) / (b' * b);
    yA = yA / gA;
    symA = qamdemod(yA, 16, 'gray');
    btA = reshape(int2bit(symA, 4, true), [], 1);
    berA(i) = berOf(btA, bits);

    % ---- Approach B: preshaped-preamble correlation + RRC matched filter + decimate ----
    c = conv(ys, conj(flip(p(:))), 'valid');
    hit = find(abs(c) >= 0.5*sum(abs(p).^2), 1); % first strong peak = frame start
    if isempty(hit), [~, hit] = max(abs(c)); end
    i0 = hit;
    z = conv(ys, conj(flip(h(:))));
    gB = (b' * z(i0 + span*sps + (0:nP-1)*sps)) / (b' * b);   % gain from MF'd preamble
    off = i0 + span*sps + nP*sps;
    nSym = floor((numel(z) - off + 1)/sps);
    yB = z(off + (0:nSym-1)*sps) / gB;
    symB = qamdemod(yB, 16, 'gray');
    btB = reshape(int2bit(symB, 4, true), [], 1);
    berB(i) = berOf(btB, bits);

    fprintf('SNR = %2d dB   BER decimation = %10.3e   BER preshaped-corr+MF = %10.3e\n', ...
        SNRdB(i), berA(i), berB(i));
end

figure('Name', 'decimation vs matched filter');
semilogy(SNRdB, berA, 'o-', 'DisplayName', 'A: decimate only'); hold on;
semilogy(SNRdB, berB, 's-', 'DisplayName', 'B: preshaped preamble corr + RRC MF + decimate');
grid on; xlabel('E_s/N_0 (dB)'); ylabel('BER after Hamming(15,11) decode'); legend('Location', 'best');
title('rx approach comparison (16-QAM, sps = 8, AWGN)');
saveas(gcf, '/tmp/ber_compare.png');
fprintf('DONE\n');
