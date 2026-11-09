addpath('.');
bits = src(); bits = bits(:);
[txw, ~] = tx(); txw = txw(:);
sps = 8; beta = 0.35; span = 8;
h = rcosdesign(beta, span, sps); h = h(:);
bobj = comm.BarkerCode(Length=13, SamplesPerFrame=26); b = bobj(); b = b(:);
nP = numel(b);
p = conv(upsample(b, sps), h) * sqrt(sps); p = p(:);

% true tx symbols (replicate tx internals)
cw = encode(bits(:), 15, 11);
pad = mod(-numel(cw), 4); if pad ~= 0, cw = [cw; zeros(pad, 1)]; end
sym0 = bit2int(reshape(cw, 4, []), 4, true); sym0 = sym0(:);
xmap = qammod(sym0, 16, 'gray', InputType='integer'); xmap = xmap(:);
fprintf('qamdemod roundtrip err: %d\n', sum(qamdemod(xmap, 16, 'gray') ~= sym0));

ys = txw;   % noiseless

% --- sample-rate preshaped-preamble correlation (approach B) ---
c = conv(ys, conj(flip(p(:))), 'valid');
hit = find(abs(c) >= 0.5*sum(abs(p).^2), 1);
if isempty(hit), [~, hit] = max(abs(c)); end
i0B = hit;
fprintf('B: i0B=%d (window start, expect 1), peak=%.1f, c(1)=%.1f\n', i0B, max(abs(c)), abs(c(1)));
z = conv(ys, conj(flip(h(:))));
g = (b' * z(i0B + span*sps + (0:nP-1)*sps)) / (b' * b);
off = i0B + span*sps + nP*sps;
nSym = floor((numel(z) - off + 1)/sps);
yB = z(off + (0:nSym-1)*sps) / g;
fprintf('B: off=%d nSym=%d (payload=%d) g=%.4f\n', off, nSym, numel(xmap), g);
for sh = -3:3
    n = min(numel(yB), numel(xmap)) - abs(sh);
    if sh >= 0, e = mean(abs(yB(sh+1:sh+n) - xmap(1:n)).^2); else, e = mean(abs(yB(1:n) - xmap(1-sh:end)).^2); end
    fprintf('  shift %+d: mean sq err %.6f\n', sh, e);
end
fprintf('B: sym err = %d / %d\n', sum(qamdemod(yB(1:numel(xmap)), 16, 'gray') ~= sym0), numel(sym0));
fprintf('DONE\n');
