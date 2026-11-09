%% Adapted by D.E. from @Matt on MATLAB Answers

% Read the image file as bytes
% fid = fopen('input.jpg', 'rb');
% imgBytes = fread(fid, inf, 'uint8');
% fclose(fid);
% 
% 
% % Convert bytes to bits
% imgBits = reshape(de2bi(imgBytes, 8, 'left-msb')', [], 1); % Column vector
% 
% % Pad bits to be a multiple of 144
% padLength = mod(144 - mod(length(imgBits), 144), 144);
% imgBitsPadded = [imgBits; zeros(padLength, 1)];
% 
% % Save for use in Simulink (optional)
% save('imgBitsPadded.mat', 'imgBitsPadded');
% 
% 
% function bitsOut = getImageBits()
%     persistent imgBits idx
% 
%     if isempty(imgBits)
%         temp = load('imgBitsPadded.mat');
%         imgBits = temp.imgBitsPadded;
%         idx = 1;
%     end
% 
%     % Output 144 bits per call
%     if idx + 143 <= length(imgBits)
%         bitsOut = imgBits(idx:idx+143);
%         idx = idx + 144;
%     else
%         bitsOut = zeros(144,1); % Or wrap around
%     end
% end
% 
% 
% % Remove padding if added
% rxBits = rxBits(1:end-padLength);
% 
% % Convert bits back to bytes
% rxBytes = bi2de(reshape(rxBits, 8, [])', 'left-msb');
% 
% % Write bytes to file
% fid = fopen('output.jpg', 'wb');
% fwrite(fid, rxBytes, 'uint8');


function imgBitsPadded = src()

    % Get folder containing this file (function/app) or fallback to editor/pwd for scripts
    scriptFull = mfilename("fullpath");
    if ~isempty(scriptFull)
        scriptDir = fileparts(scriptFull);
    else
        try
            editorFile = matlab.desktop.editor.getActiveFilename;
            if ~isempty(editorFile)
                scriptDir = fileparts(editorFile);
            else
                scriptDir = pwd;
            end
        catch
            scriptDir = pwd;
        end
    end
    
    % Build portable path and open
    imgPath = fullfile(scriptDir, 'assets', 'input.jpeg');
    fid = fopen(imgPath, 'rb');
    if fid == -1
        error('Failed to open file: %s', imgPath);
    end
    imgBytes = fread(fid, inf, 'uint8');
    fclose(fid);
    
    
    % Convert bytes to bits
    imgBits = reshape(de2bi(imgBytes, 8, 'left-msb')', [], 1); % Column vector
    
    % Pad bits to be a multiple of 144
    padLength = mod(144 - mod(length(imgBits), 144), 144);
    imgBitsPadded = [imgBits; zeros(padLength, 1)];
    
    % Save for use in Simulink (optional)
    save('imgBitsPadded.mat', 'imgBitsPadded');
end