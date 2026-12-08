%% viz - Plotting utilities for the wireless comms link
%
% Dashboard mode (as called from main.m):
%   viz(txSymbols, rxSymbols, sourceData, decodedData, txState, channelState, rxState)
%       Opens one figure per plot: waveform, spectrum, constellation
%       (before/after channel), eye diagram, bit errors, image comparison,
%       channel, EVM, summary.
%
% Individual plots (each one is a separate local function below; reachable
% through the dispatcher as well):
%   viz('waveform',      txSig, rxSig, fs)
%   viz('spectrum',      txSig, rxSig, fs, txLabel, rxLabel)   % labels default to TX/RX
%   viz('constellation', txSyms, rxSyms, k)   % k = bits/symbol, default 4
%   viz('eye',           sig, sps, label)
%   viz('bits',          sourceBits, decodedBits)
%   viz('image',         sourceBits, decodedBits)  % input jpeg vs reconstructed output.jpeg
%   viz('evm',           txSyms, rxSyms, k)
%   viz('channel',       channelState, pathGains)
%   viz('summary',       txSymbols, rxSymbols, sourceData, decodedData, ...)
%   viz('all', ...)
%
% Signals/parameters are pulled out of the state structs by field name when
% present (e.g. txState.txSignal, rxState.rxSignal, txState.sps, txState.fs,
% channelState.pathGains); if a state is passed as a raw numeric vector it is
% used directly. Missing data is skipped, so the dashboard still runs while
% parts of the link (e.g. rx.m) are still stubs.

function viz(varargin)
    if isempty(varargin)
        help(mfilename('fullpath'));
        return;
    end
    if ischar(varargin{1}) || isstring(varargin{1})
        name = lower(char(varargin{1}));
        args = varargin(2:end);
        switch name
            case 'waveform',      safeCall(@plotWaveform, args);
            case 'spectrum',      safeCall(@plotSpectrum, args);
            case 'constellation', safeCall(@plotConstellation, args);
            case 'eye',           safeCall(@plotEye, args);
            case 'bits',          safeCall(@plotBits, args);
            case 'image',         safeCall(@plotImageCompare, args);
            case 'evm',           safeCall(@plotEvm, args);
            case 'channel',       safeCall(@plotChannel, args);
            case 'summary',       safeCall(@plotSummary, args);
            case 'all',           safeCall(@runDashboard, args);
            otherwise
                error('viz:unknownPlot', ...
                    ['Unknown plot "%s". Use one of: waveform, spectrum, ', ...
                     'constellation, eye, bits, image, evm, channel, summary, all.'], name);
        end
        return;
    end
    % Dashboard mode: viz(txSymbols, rxSymbols, sourceData, decodedData, ...)
    safeCall(@runDashboard, varargin);
end

%% Dashboard: run every plot with whatever data is available

function runDashboard(txSymbols, rxSymbols, sourceData, decodedData, txState, channelState, rxState)
    if nargin < 1, txSymbols = []; end
    if nargin < 2, rxSymbols = []; end
    if nargin < 3, sourceData = []; end
    if nargin < 4, decodedData = []; end
    if nargin < 5, txState = []; end
    if nargin < 6, channelState = []; end
    if nargin < 7, rxState = []; end

    sigNames  = {'txSignal','rxSignal','signal','waveform','baseband','tx','rx','txs','ys','y','out'};
    txSig = digSignal(txState, sigNames);
    rxSig = digSignal(rxState, sigNames);
    if isempty(rxSig), rxSig = digSignal(channelState, {'rxSignal','ys','y'}); end
    if isempty(txSig), txSig = toSymbols(txSymbols); end
    if isempty(rxSig), rxSig = toSymbols(rxSymbols); end

    fsNames = {'fs','Fs','FS','sampleRate','SampleRate'};
    fs = digParam(txState, fsNames, []);
    if isempty(fs), fs = digParam(rxState, fsNames, []); end
    if isempty(fs), fs = digParam(channelState, [fsNames, 'SampleRate'], 1); end
    if isempty(fs) || ~isnumeric(fs) || fs <= 0, fs = 1; end

    sps = digParam(txState, {'sps','SPS','samplesPerSymbol','oversamplingFactor','osf'}, []);
    if isempty(sps), sps = estimateSps(txSig, numel(toSymbols(txSymbols))); end
    if isempty(sps) || ~isnumeric(sps) || sps < 1, sps = 1; end
    sps = round(sps);

    pathGains = digRaw(channelState, {'pathGains','gains','pathGain','h','cir'});

    % Bits/symbol from the tx state's QAM order; fall back to 16-QAM when the
    % state doesn't carry M (e.g. viz called without a txState).
    k = round(log2(digParam(txState, {'M','modOrder'}, 16)));
    if isempty(k) || k < 1, k = 4; end

    safeCall(@plotWaveform,      {txSig, rxSig, fs});
    safeCall(@plotSpectrum,      {txSig, rxSig, fs});
    safeCall(@plotConstellation, {txSymbols, rxSymbols, k});
    if ~isempty(rxSig), safeCall(@plotEye, {rxSig, sps, 'RX'}); end
    if ~isempty(txSig), safeCall(@plotEye, {txSig, sps, 'TX'}); end
    safeCall(@plotBits,          {sourceData, decodedData});
    safeCall(@plotImageCompare,  {sourceData, decodedData});
    safeCall(@plotChannel,       {channelState, pathGains});
    safeCall(@plotEvm,           {txSymbols, rxSymbols, k});
    safeCall(@plotSummary,       {txSymbols, rxSymbols, sourceData, decodedData, txState, channelState, rxState});
end

%% Waveform: time-domain I/Q of TX and RX baseband signals

function plotWaveform(txSig, rxSig, fs)
    if nargin < 1, txSig = []; end
    if nargin < 2, rxSig = []; end
    if nargin < 3 || isempty(fs) || ~isnumeric(fs) || fs <= 0, fs = 1; end
    if isempty(txSig) && isempty(rxSig), return; end
    getFig('Waveform (time domain)');
    nAx = double(~isempty(txSig)) + double(~isempty(rxSig));
    ax = 0;
    if ~isempty(txSig)
        ax = ax + 1; subplot(nAx, 1, ax);
        plotSig(txSig, fs); title('TX baseband');
    end
    if ~isempty(rxSig)
        ax = ax + 1; subplot(nAx, 1, ax);
        plotSig(rxSig, fs); title('RX baseband');
    end
end

function plotSig(sig, fs)
    sig = sig(:);
    maxPts = 8192;                       % cap so long captures stay readable
    if numel(sig) > maxPts, sig = sig(1:maxPts); end
    if fs == 1
        x = 0:numel(sig)-1; xlab = 'Samples';
    else
        x = (0:numel(sig)-1)/fs; xlab = 'Time (s)';
    end
    plot(x, real(sig), 'Color', [0.1 0.4 0.9], 'DisplayName', 'I'); hold on;
    plot(x, imag(sig), 'Color', [0.9 0.4 0.1], 'DisplayName', 'Q');
    grid on; xlabel(xlab); ylabel('Amplitude'); legend('Location', 'best');
end

%% Spectrum: peak-normalized PSD of TX and RX (manual Hann + fft, no SP toolbox)

function plotSpectrum(txSig, rxSig, fs, txLabel, rxLabel)
    if nargin < 1, txSig = []; end
    if nargin < 2, rxSig = []; end
    if nargin < 3 || isempty(fs) || ~isnumeric(fs) || fs <= 0, fs = 1; end
    if nargin < 4 || isempty(txLabel), txLabel = 'TX'; end
    if nargin < 5 || isempty(rxLabel), rxLabel = 'RX'; end
    if isempty(txSig) && isempty(rxSig), return; end
    getFig('Spectrum (PSD)');
    hold on; grid on;
    plotPsd(txSig, fs, [0.1 0.4 0.9], char(txLabel));
    plotPsd(rxSig, fs, [0.9 0.4 0.1], char(rxLabel));
    if fs == 1, xlabel('Normalized frequency (cycles/sample)');
    else,       xlabel('Frequency (Hz)'); end
    ylabel('PSD (dB, peak-normalized)');
    title('Power spectral density');
    legend('Location', 'best');
end

function plotPsd(sig, fs, color, label)
    if isempty(sig), return; end
    sig = sig(:);
    N = numel(sig);
    if N < 2, return; end
    w = 0.5 - 0.5*cos(2*pi*(0:N-1)'/(N-1));   % Hann window
    X = fftshift(fft(sig .* w));
    psd = 20*log10(abs(X)/sum(w) + eps);
    psd = psd - max(psd);
    f = (-floor(N/2):ceil(N/2)-1)' * (fs/N);
    plot(f, psd, 'Color', color, 'DisplayName', label);
end

%% Constellation: TX (before channel) vs RX (after channel), ideal grid on top

function plotConstellation(txSyms, rxSyms, k)
    if nargin < 1, txSyms = []; end
    if nargin < 2, rxSyms = []; end
    if nargin < 3 || isempty(k), k = 4; end
    txS = toSymbols(txSyms, k);
    rxS = toSymbols(rxSyms, k);
    if isempty(txS) && isempty(rxS), return; end
    ideal = qammod((0:2^k-1)', 2^k, 'gray');
    evm = evmCalc(txS, rxS);
    getFig('Constellation (before/after channel)');
    subplot(1, 2, 1);
    plot(real(ideal), imag(ideal), 'k+', 'MarkerSize', 12, 'LineWidth', 1.5); hold on;
    if ~isempty(txS)
        scatter(real(txS), imag(txS), 14, [0.1 0.4 0.9], 'filled', 'MarkerFaceAlpha', 0.35);
    end
    axis equal; grid on; xlabel('I'); ylabel('Q');
    title(sprintf('TX symbols (before channel), %d pts', numel(txS)));
    subplot(1, 2, 2);
    plot(real(ideal), imag(ideal), 'k+', 'MarkerSize', 12, 'LineWidth', 1.5); hold on;
    if ~isempty(rxS)
        scatter(real(rxS), imag(rxS), 14, [0.9 0.3 0.1], 'filled', 'MarkerFaceAlpha', 0.35);
    end
    axis equal; grid on; xlabel('I'); ylabel('Q');
    if isfinite(evm)
        title(sprintf('RX symbols (after channel), %d pts, EVM = %.2f %%', numel(rxS), evm));
    else
        title(sprintf('RX symbols (after channel), %d pts', numel(rxS)));
    end
end

%% Eye diagram: overlay 2-symbol-period traces of I and Q

function plotEye(sig, sps, label)
    if nargin < 1 || isempty(sig), return; end
    if nargin < 2 || isempty(sps) || ~isnumeric(sps) || sps < 1, sps = 1; end
    sps = round(sps);
    if nargin < 3 || isempty(label), label = 'signal'; end
    sig = sig(:);
    segLen = 2*sps;                       % two symbol periods per trace
    nSeg = floor(numel(sig)/segLen);
    if nSeg < 2 && sps > 1
        segLen = sps; nSeg = floor(numel(sig)/segLen);
    end
    if nSeg < 1, return; end
    nSeg = min(nSeg, 4000);
    segs = reshape(sig(1:nSeg*segLen), segLen, nSeg);
    t = (0:segLen-1)/sps;                 % x-axis in symbol periods
    getFig(['Eye diagram - ' char(label)]);
    sIdx = min(sps+1, segLen);            % sampling instant within a trace
    subplot(2, 1, 1);
    plot(t, real(segs), 'Color', [0.1 0.4 0.9], 'LineWidth', 0.6); hold on;
    plot(t(sIdx), real(segs(sIdx, :)), 'r.', 'MarkerSize', 8);
    grid on; xlabel('Symbol periods'); ylabel('I');
    title(sprintf('Eye diagram (%s), sps = %d, %d traces', char(label), sps, nSeg));
    subplot(2, 1, 2);
    plot(t, imag(segs), 'Color', [0.9 0.4 0.1], 'LineWidth', 0.6); hold on;
    plot(t(sIdx), imag(segs(sIdx, :)), 'r.', 'MarkerSize', 8);
    grid on; xlabel('Symbol periods'); ylabel('Q');
end

%% Bits: source vs decoded bitstream, errors marked, BER in the title

function plotBits(sourceBits, decodedBits)
    if nargin < 1, sourceBits = []; end
    if nargin < 2, decodedBits = []; end
    a = double(sourceBits(:));
    b = double(decodedBits(:));
    n = min(numel(a), numel(b));
    if n == 0, return; end
    [ber, nErr] = berCalc(a, b);
    nShow = min(n, 400);
    errMask = a(1:nShow) ~= b(1:nShow);
    getFig('Bits (source vs decoded)');
    stem(0:nShow-1, a(1:nShow), 'Color', [0.1 0.4 0.9], 'Marker', 'none', 'DisplayName', 'source'); hold on;
    stem(0:nShow-1, b(1:nShow), 'Color', [0.9 0.4 0.1], 'Marker', 'none', 'DisplayName', 'decoded');
    if any(errMask)
        stem(find(errMask)-1, 1.15*ones(sum(errMask), 1), 'Color', [0.8 0 0], ...
            'Marker', 'x', 'LineStyle', 'none', 'DisplayName', 'errors');
    end
    ylim([-0.2 1.4]);
    grid on; xlabel('Bit index'); ylabel('Bit');
    title(sprintf('First %d of %d bits, BER = %.4f (%d errors)', nShow, n, ber, nErr));
    legend('Location', 'best');
end

%% Image: rebuild the output JPEG from the decoded bits, save it, compare with input

function plotImageCompare(sourceBits, decodedBits)
    if nargin < 1, sourceBits = []; end
    if nargin < 2, decodedBits = []; end
    if isempty(sourceBits) || isempty(decodedBits), return; end

    % Original image bytes (the file src.m reads) give the true bit count,
    % so padding added by src/tx can be trimmed off the decoded stream
    srcFile = which('src');
    if isempty(srcFile), srcFile = fullfile(pwd, 'src.m'); end
    scriptDir = fileparts(srcFile);
    inPath = fullfile(scriptDir, 'assets', 'input.jpeg');
    if ~isfile(inPath), return; end
    fid = fopen(inPath, 'rb');  imgBytes = fread(fid, inf, 'uint8');  fclose(fid);
    nBits = 8 * numel(imgBytes);

    % Bits -> bytes: inverse of int2bit(imgBytes, 8, true) in src.m
    rx = double(decodedBits(:));
    nBytes = floor(min(nBits, numel(rx)) / 8);
    if nBytes < 1, return; end
    outBytes = uint8(bit2int(reshape(rx(1:nBytes*8), 8, []), 8, true))';

    outPath = fullfile(scriptDir, 'output.jpeg');
    fid = fopen(outPath, 'wb');  fwrite(fid, outBytes, 'uint8');  fclose(fid);

    nErr = sum(outBytes(:) ~= imgBytes(1:nBytes));

    getFig('Image (input vs reconstructed)');
    subplot(1, 2, 1);
    imshow(imread(inPath));
    title(sprintf('input: input.jpeg (%d bytes)', numel(imgBytes)));
    subplot(1, 2, 2);
    try
        imshow(imread(outPath));
        title(sprintf('reconstructed: output.jpeg (%d/%d byte errors)', nErr, nBytes));
    catch
        axis off;
        title(sprintf('output.jpeg written (%d/%d byte errors, not decodable)', nErr, nBytes));
    end
end

%% Channel: path-gain time series + distribution + info struct dump

function plotChannel(channelState, pathGains)
    if nargin < 1, channelState = []; end
    if nargin < 2 || isempty(pathGains)
        pathGains = digRaw(channelState, {'pathGains','gains','pathGain','h','cir'});
    end
    g = [];
    if iscell(pathGains) && ~isempty(pathGains)
        n = numel(pathGains{1});
        g = zeros(n, 1);
        for i = 1:numel(pathGains)         % sum power across paths
            gi = abs(pathGains{i}(:));
            m = min(n, numel(gi));
            g(1:m) = g(1:m) + gi(1:m).^2;
        end
        g = sqrt(g);
    elseif isnumeric(pathGains) && numel(pathGains) > 1
        g = abs(pathGains(:));
    end
    getFig('Channel');
    nAx = 0;
    if ~isempty(g) && numel(g) > 1
        subplot(2, 2, 1);
        plot(20*log10(g + eps)); grid on;
        ylabel('Path gain (dB)'); title('Channel gain over time');
        subplot(2, 2, 2);
        histogram(g, 40); grid on;
        xlabel('|gain|'); ylabel('count'); title('Gain distribution');
        nAx = 2;
    end
    if isstruct(channelState)
        if nAx == 2, sp = [3 4]; else, sp = [1 2]; end
        subplot(2, 2, sp); axis off;
        txt = {};
        fn = fieldnames(channelState);
        for i = 1:min(numel(fn), 14)
            v = channelState.(fn{i});
            if isnumeric(v) && numel(v) <= 6
                txt{end+1} = sprintf('%s = %s', fn{i}, mat2str(v));
            elseif ischar(v) || isstring(v)
                txt{end+1} = sprintf('%s = %s', fn{i}, char(v));
            end
        end
        text(0, 1, txt, 'VerticalAlignment', 'top', 'FontName', 'monospaced', 'FontSize', 10);
        title('Channel info');
    elseif nAx == 0
        subplot(1, 1, 1); axis off;
        text(0.5, 0.5, 'No channel data available', 'HorizontalAlignment', 'center');
    end
end

%% EVM: error-vector histogram and EVM over time

function plotEvm(txSyms, rxSyms, k)
    if nargin < 1, txSyms = []; end
    if nargin < 2, rxSyms = []; end
    if nargin < 3 || isempty(k), k = 4; end
    txS = toSymbols(txSyms, k);
    rxS = toSymbols(rxSyms, k);
    n = min(numel(txS), numel(rxS));
    if n < 2, return; end
    txS = txS(1:n); rxS = rxS(1:n);
    err = abs(rxS - txS);
    pRef = mean(abs(txS).^2);
    if pRef <= 0, return; end
    evm = 100*sqrt(mean(err.^2)/pRef);
    getFig('EVM (error vector magnitude)');
    subplot(2, 1, 1);
    histogram(err, 50); grid on;
    xlabel('|rx - tx|'); ylabel('count');
    title(sprintf('Error vector magnitude, EVM = %.2f %%', evm));
    subplot(2, 1, 2);
    win = max(1, round(n/100));
    plot(100*sqrt(movmean(err.^2, win)/pRef)); grid on;
    xlabel('Symbol index'); ylabel('EVM (%)');
    title(sprintf('EVM over time (moving average, win = %d)', win));
end

%% Summary: text dashboard with the headline link metrics

function plotSummary(txSymbols, rxSymbols, sourceData, decodedData, txState, channelState, rxState)
    if nargin < 1, txSymbols = []; end
    if nargin < 2, rxSymbols = []; end
    if nargin < 3, sourceData = []; end
    if nargin < 4, decodedData = []; end
    if nargin < 5, txState = []; end
    if nargin < 6, channelState = []; end
    if nargin < 7, rxState = []; end
    txS = toSymbols(txSymbols, 4);
    rxS = toSymbols(rxSymbols, 4);
    [ber, nErr] = berCalc(sourceData, decodedData);
    evm = evmCalc(txS, rxS);
    fs = digParam(txState, {'fs','Fs','FS','sampleRate','SampleRate'}, NaN);
    if isnan(fs), fs = digParam(rxState, {'fs','Fs','FS','sampleRate','SampleRate'}, NaN); end
    sps = digParam(txState, {'sps','SPS','samplesPerSymbol','oversamplingFactor','osf'}, NaN);
    lines = { '--- Link summary ---', ...
        sprintf('Source bits:   %d', numel(sourceData)), ...
        sprintf('Decoded bits:  %d', numel(decodedData)), ...
        sprintf('TX symbols:    %d', numel(txS)), ...
        sprintf('RX symbols:    %d', numel(rxS)), ...
        sprintf('BER:           %.4f (%d errors)', ber, nErr), ...
        sprintf('EVM:           %.2f %%', evm), ...
        sprintf('Sample rate:   %g', fs), ...
        sprintf('Samples/sym:   %d', sps) };
    if isstruct(channelState)
        if isfield(channelState, 'KFactor')
            lines{end+1} = sprintf('Rician K:      %g', channelState.KFactor);
        end
        if isfield(channelState, 'MaximumDopplerShift')
            lines{end+1} = sprintf('Max Doppler:   %g Hz', channelState.MaximumDopplerShift);
        end
    end
    getFig('Link summary');
    axis off;
    text(0.02, 0.98, lines, 'VerticalAlignment', 'top', 'FontName', 'monospaced', 'FontSize', 11);
    title('Link summary');
end

%% Helpers

function safeCall(f, args)
    try
        f(args{:});
    catch ME
        warning('viz:plotFailed', 'Plot "%s" failed: %s', func2str(f), ME.message);
    end
end

% Reuse an existing figure window with the same name instead of stacking new ones
function f = getFig(name)
    f = findobj('Type', 'figure', 'Name', name);
    if isempty(f)
        f = figure('Name', name, 'NumberTitle', 'off');
    else
        f = f(1);
        figure(f);
        clf(f);
    end
end

% Pull a raw value (numeric or cell) out of a struct by field name, or use a
% raw numeric/cell argument directly
function v = digRaw(x, names)
    v = [];
    if isstruct(x)
        for i = 1:numel(names)
            if isfield(x, names{i})
                c = x.(names{i});
                if (isnumeric(c) || iscell(c)) && ~isempty(c)
                    v = c; return;
                end
            end
        end
    elseif (isnumeric(x) || iscell(x)) && ~isempty(x)
        v = x;
    end
end

% Same, but restricted to usable numeric signals (column vector, len > 1)
function sig = digSignal(x, names)
    sig = digRaw(x, names);
    if iscell(sig) || ~isnumeric(sig) || numel(sig) < 2
        sig = [];
    else
        sig = sig(:);
    end
end

% Pull a scalar parameter (fs, sps, ...) out of a state struct
function v = digParam(state, names, default)
    v = default;
    if ~isstruct(state), return; end
    for i = 1:numel(names)
        if isfield(state, names{i})
            c = state.(names{i});
            if isnumeric(c) && isscalar(c) && ~isempty(c)
                v = c; return;
            end
        end
    end
end

% Complex symbols pass through; real 0/1 data is mapped through the same
% gray 2^k-QAM mapper tx uses; anything else real is used as-is
function syms = toSymbols(x, k)
    syms = [];
    if isempty(x), return; end
    x = x(:);
    if ~isreal(x)
        syms = x;
        return;
    end
    if ~isnumeric(x), return; end
    if nargin < 2 || isempty(k), k = 4; end
    n = floor(numel(x)/k)*k;
    if n < k
        syms = x;
        return;
    end
    try
        syms = qammod(reshape(double(x(1:n)), [], k), 2^k, 'gray', 'InputType', 'bit');
        syms = syms(:);
    catch
        syms = x;                         % not bits (e.g. PAM levels) - plot raw
    end
end

% Guess samples-per-symbol from signal length vs symbol count
function sps = estimateSps(sig, nSyms)
    sps = [];
    if isempty(sig) || isempty(nSyms) || nSyms < 1, return; end
    r = numel(sig)/nSyms;
    if r >= 1, sps = max(1, round(r)); end
end

function [ber, nErr] = berCalc(a, b)
    ber = NaN; nErr = NaN;
    if isempty(a) || isempty(b), return; end
    a = a(:); b = b(:);
    n = min(numel(a), numel(b));
    if n == 0, return; end
    nErr = sum(a(1:n) ~= b(1:n));
    ber = nErr/n;
end

function evm = evmCalc(txS, rxS)
    evm = NaN;
    if isempty(txS) || isempty(rxS), return; end
    n = min(numel(txS), numel(rxS));
    if n == 0, return; end
    pRef = mean(abs(txS(1:n)).^2);
    if pRef <= 0, return; end
    evm = 100*sqrt(mean(abs(rxS(1:n) - txS(1:n)).^2)/pRef);
end
