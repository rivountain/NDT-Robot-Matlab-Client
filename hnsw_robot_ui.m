classdef WaveCheck < matlab.apps.AppBase

    % Properties that correspond to app components
    properties (Access = public)
        UIFigure                        matlab.ui.Figure
        Panel_2                         matlab.ui.container.Panel
        UIAxes                          matlab.ui.control.UIAxes
        SettingsPanel                   matlab.ui.container.Panel
        ButtonGroup                     matlab.ui.container.ButtonGroup
        SDButton                        matlab.ui.control.RadioButton
        StreamButton                    matlab.ui.control.RadioButton
        ToFButton                       matlab.ui.control.RadioButton
        ThresholdEditField              matlab.ui.control.NumericEditField
        ThresholdEditFieldLabel         matlab.ui.control.Label
        SampleFreqDropDown              matlab.ui.control.DropDown
        SampleFreqMHzDropDownLabel      matlab.ui.control.Label
        stepYEditField                  matlab.ui.control.NumericEditField
        stepYEditFieldLabel             matlab.ui.control.Label
        stepXEditField                  matlab.ui.control.NumericEditField
        stepXEditFieldLabel             matlab.ui.control.Label
        YEditField                      matlab.ui.control.NumericEditField
        YinchEditFieldLabel             matlab.ui.control.Label
        XEditField                      matlab.ui.control.NumericEditField
        XinchEditFieldLabel             matlab.ui.control.Label
        SampleRateEditField             matlab.ui.control.NumericEditField
        SampleRatetimesEditFieldLabel   matlab.ui.control.Label
        InfoTextArea                    matlab.ui.control.TextArea
        RefreshButton                   matlab.ui.control.Button
        StatusLamp                      matlab.ui.control.Lamp
        BrowseButton                    matlab.ui.control.Button
        StartReceivingButton            matlab.ui.control.Button
        ConnectButton                   matlab.ui.control.Button
        SavedFolderEditField            matlab.ui.control.EditField
        SaveatEditFieldLabel            matlab.ui.control.Label
        SampleSizeEditField             matlab.ui.control.NumericEditField
        SampleSizepointsEditFieldLabel  matlab.ui.control.Label
        COMDropDown                     matlab.ui.control.DropDown
        COMDropDownLabel                matlab.ui.control.Label
    end

    
    properties (Access = private)
        SerialPortObj               % Serial Port
        SavePath = pwd;             % Directory to save wave data and picture
        IsReceiving                 % Data transfering or not

        WaveformData                % Data received
        WaveformData_V              % Convert LSB data to Volt
        WaveformLine                % Placeholder for waveform line

        ToFData                     % Storage all sessions' ToF, e.g., ToFData{1} = [tof1, tof2..]
        ToFMeanData                 % Average ToF in each session
        ToFStdData                  % Std of ToF data in one session
        ToFPlot_ErrorBar            % Error bar of ToF in plot
        ToFPlot_AllPoints           % All points in ToF plot
        ToFPlot_MeanLine            % Average in ToF plot
        XAxisWindow = 50;          % Number of sessions to show on the plot at once
        
        DataLength                  % Wavelength, from GUI
        SamplingFreq                % Frequency, from GUI
        Mode = 'T';                 % Modes, from GUI

        DataPointCounter            % Count pointer
        ParserState                 % WaitingForConfirm or ReceivingData
        ConfirmCounter              % C: counter
        SessionFolderCounter = 1;   % Folder counter
        WaveInSessionCounter        % Waveform counter
        TotalWavesInSession         % Rate counter

        LogFileID                   % Log file ID
        CurrentLogFilePath          % Stores current log file
    end
    
    methods (Access = private)
        % Serial data callback
        function serialDataCallback(app, ~, ~)
            try
                % Readline
                receivedLine = readline(app.SerialPortObj);
                receivedLine = strtrim(receivedLine);       % delete space
                if isempty(receivedLine), return; end       % ignore if NULL line

                if ~app.IsReceiving
                    % Serial Monitor Mode
                    app.log(['' receivedLine]);
                    return;
                end

                % Seperated by ':'
                parts = split(receivedLine, ':');
                if numel(parts) ~= 2
                    app.log(['' receivedLine]);
                    return;
                end
                
                prefix = parts{1};
                valueStr = parts{2};

                switch prefix
                    case 'C'
                        app.ConfirmCounter = app.ConfirmCounter + 1;
                        strValue = valueStr;
                        numValue = str2double(valueStr);

                        switch app.ConfirmCounter
                            case 1
                                app.SamplingFreq = numValue;
                                app.SampleFreqDropDown.Value = strValue;
                                app.log(sprintf('Confirm 1/4: Sampling Frequency set to %g MHz', numValue));
                            case 2
                                app.DataLength = numValue;
                                app.SampleSizeEditField.Value = numValue;
                                app.log(sprintf('Confirm 2/4: Data Size set to %d', numValue));
                            case 3
                                app.TotalWavesInSession = numValue;
                                app.SampleRateEditField.Value = numValue;
                                app.log(sprintf('Confirm 3/4: Sampling Rate set to %d', numValue));
                            case 4
                                app.Mode = strValue;
                                app.log(sprintf('Confirm 4/4: Data mode set to %s', strValue));
                                app.WaveInSessionCounter = 0;
                                if strcmp(app.Mode, 'T')
                                    % cla(app.UIAxes);
                                    % set(app.ToFPlot_ErrorBar, 'XData', NaN, 'YData', NaN, 'YNegativeDelta', NaN, 'YPositiveDelta', NaN);
                                    % Clear the data from our two scatter plot objects for the new session
                                    % set(app.ToFPlot_AllPoints, 'XData', NaN, 'YData', NaN);
                                    % set(app.ToFPlot_MeanLine, 'XData', NaN, 'YData', NaN);
                                    % title(app.UIAxes, 'ToF Measurement');
                                    xlabel(app.UIAxes, 'Session Index');
                                    ylabel(app.UIAxes, 'ToF (\mus)');
                                    grid(app.UIAxes, 'on');
                                    
                                    % New array for current session
                                    app.ToFData{app.SessionFolderCounter} = [];

                                elseif strcmp(app.Mode, 'S')
                                    cla(app.UIAxes);
                                    app.prepareForNewWave();
                                end

                                app.ParserState = "ReceivingData";      % Switch State
                        end

                    case 'D'
                        % --- RECOVERY LOGIC ---
                        % If we see data but are still waiting for confirmation, 
                        % it means we missed the "Confirm 4" message. Force start now!
                        if app.ParserState == "WaitingForConfirm"
                             app.ParserState = "ReceivingData";
                             app.log('WARNING: Missed Confirm 4, but Data stream detected. Force-starting session.');
                             
                             % If needed, re-initialize plot for new wave here
                             if strcmp(app.Mode, 'S')
                                 cla(app.UIAxes);
                                 app.prepareForNewWave();
                             end
                        end
                        
                        if app.ParserState == "ReceivingData"
                            if strcmp(valueStr, 'EOD')
                                % Finished one waveform
                                app.WaveInSessionCounter = app.WaveInSessionCounter + 1;
                                app.log(sprintf('Wave %d/%d Finished (EOD).', app.WaveInSessionCounter, app.TotalWavesInSession));
                                
                                % Save
                                app.saveCurrentWaveData();
                                
                                % Go next one
                                if app.WaveInSessionCounter < app.TotalWavesInSession
                                    cla(app.UIAxes);
                                    app.prepareForNewWave();
                                else
                                    app.log('All Finished, wait for I:FINISH...');
                                end
                            else
                                % Data value
                                app.DataPointCounter = app.DataPointCounter + 1;
                                if app.DataPointCounter <= app.DataLength
                                    val = str2double(valueStr);
                                    % --- SAFETY CHECK START ---
                                    % If data is corrupted (NaN), ignore it and hold the previous value.
                                    if isnan(val)
                                        if app.DataPointCounter > 1
                                            val = app.WaveformData(app.DataPointCounter - 1); % Use previous value
                                        else
                                            val = 0; % Default for the very first point
                                        end
                                        app.log('WARNING: Glitch detected (NaN). Replaced with previous value.');
                                    end
                                    app.WaveformData(app.DataPointCounter) = val;

                                    if mod(app.DataPointCounter, 100) == 0
                                        app.WaveformData_V = app.WaveformData * 5/256;  % LSB to V
                                        % set(app.WaveformLine, 'YData', app.WaveformData);
                                        set(app.WaveformLine, 'YData', app.WaveformData_V);
                                        drawnow('limitrate');
                                    end
                                end
                            end
                        end

                    case 'T'
                        if app.ParserState == "ReceivingData"
                            if strcmp(valueStr, 'EOT')
                                % Finish one wave ToF
                                app.WaveInSessionCounter = app.WaveInSessionCounter + 1;
                                app.log(sprintf('ToF %d/%d Finished (EOT).', app.WaveInSessionCounter, app.TotalWavesInSession));
                                title(app.UIAxes, sprintf('Session #%d - ToF %d/%d', ...
                                    app.SessionFolderCounter, app.WaveInSessionCounter, app.TotalWavesInSession));
                            else
                                newToF = str2double(valueStr);
                                currentSession = app.SessionFolderCounter;
                                app.ToFData{currentSession}(end+1) = newToF;
                                updateToFPlot(app);
                            end
                        end

                    case 'I'
                        if strcmp(valueStr, 'FINISH') && app.ParserState == "ReceivingData"
                            app.log('Session Finished (I:FINISH).');
                            if strcmp(app.Mode, 'T')
                                currentSession = app.SessionFolderCounter;
                                sessionData = app.ToFData{currentSession};
                                if ~isempty(sessionData)
                                   app.ToFMeanData(currentSession) = mean(sessionData);
                                   % app.ToFStdData(currentSession) = std(sessionData);
                                    updateToFPlot(app);
                                    filename = sprintf('%03d.txt', currentSession);
                                    fullPath = fullfile(app.SavePath, filename);
                                    try
                                        writematrix(sessionData(:), fullPath);
                                        app.log(sprintf('Successfully saved ToF data to %s', fullPath));
                                    catch ME_save
                                        app.log(sprintf('ERROR saving file: %s', ME_save.message));
                                    end
                                %     app.SessionFolderCounter = app.SessionFolderCounter + 1;
                                % else
                                %     app.log(sprintf('Session %d finished with NO ToF data. Session count will not be incremented.', currentSession));
                                end
                                app.SessionFolderCounter = app.SessionFolderCounter + 1;
                                app.ParserState = "WaitingForConfirm";
                                app.ConfirmCounter = 0;
                                title(app.UIAxes, sprintf('Session finished, prepare for Session #%d...', app.SessionFolderCounter));
                            elseif strcmp(app.Mode, 'S')
                                % if app.DataPointCounter > 0
                                %     % Refresh UI
                                %     set(app.WaveformLine, 'YData', app.WaveformData_V);
                                %     drawnow;

                                    % Prepare for next session
                                %     app.SessionFolderCounter = app.SessionFolderCounter + 1;
                                % else
                                %     app.log(sprintf('Session %d finished with NO Waveform data. Session count will not be incremented.', app.SessionFolderCounter));
                                % end
                                % Prepare for next session
                                % Refresh UI
                                set(app.WaveformLine, 'YData', app.WaveformData_V);
                                drawnow;
                                app.SessionFolderCounter = app.SessionFolderCounter + 1;
                                app.ParserState = "WaitingForConfirm";
                                app.ConfirmCounter = 0;
                                % cla(app.UIAxes);
                                title(app.UIAxes, sprintf('Session finished, prepare for Session #%d...', app.SessionFolderCounter));
                            end   
                        elseif strcmp(valueStr, 'FINISH') && app.ParserState ~= "ReceivingData"
                            % --- RECOVERY LOGIC START ---
                            % We missed the session entirely, but the Robot has finished it.
                            % We must increment the counter to stay in sync with the robot's folder numbers.
                            app.log('CRITICAL WARNING: Missed entire session data. Incrementing counter to re-sync.');
                            
                            app.SessionFolderCounter = app.SessionFolderCounter + 1;
                            app.ParserState = "WaitingForConfirm";
                            app.ConfirmCounter = 0;
                            title(app.UIAxes, sprintf('Resyncing... Prepare for Session #%d', app.SessionFolderCounter));
                            % --- RECOVERY LOGIC END ---
                        else
                            app.log(['' receivedLine]);
                        end
                end
            catch ME
                app.log(['ERROR serialDataCallback: ' ME.message]);
            end
        end
        
        % Stop func
        function stopReceiving(app)
            app.IsReceiving = false;            
            % Clear serial obj
            if ~isempty(app.SerialPortObj) && isvalid(app.SerialPortObj)
                configureCallback(app.SerialPortObj, "off");
                delete(app.SerialPortObj);
            end
            app.SerialPortObj = [];
            pause(0.2);
            app.StartReceivingButton.Text = 'Start Parser';
            app.StartReceivingButton.Enable = "off";
            app.StartReceivingButton.BackgroundColor = [0.94, 0.94, 0.94];
            app.ConnectButton.Enable = 'on';
            app.ConnectButton.Text = 'Connect';
            app.StatusLamp.Color = [0.8, 0.8, 0.8];
            title(app.UIAxes, 'Serial Disconnected.');
            app.log('Serial Disconnected.');
            app.updateCOMPortList();
            app.log('Serial COM Port Refreshed.');
            % Enable UI
            app.COMDropDown.Enable = 'on';
            app.SampleSizeEditField.Enable = 'on';
            app.SampleFreqDropDown.Enable = 'on';
            app.SampleRateEditField.Enable = "on";
            app.YEditField.Enable = "on";
            app.XEditField.Enable = "on";
            app.stepYEditField.Enable = "on";
            app.stepXEditField.Enable = "on";
        end

        % log function
        function log(app, message)
            timestamp = datetime('now','TimeZone','local','Format','HH:mm');
            timestamp = string(timestamp);
            logEntry = sprintf('%s>>: %s', timestamp, message);
            
            % --- UI UPDATE ---
            % Add new entry to the top
            currentList = app.InfoTextArea.Value;
            newList = [{logEntry}; currentList];
            
            % Limit to 50 lines
            % If we have more than 30 lines, delete the oldest ones (the bottom ones)
            if length(newList) > 30
                newList = newList(1:30); 
            end
            
            % 3. Update the Screen
            app.InfoTextArea.Value = newList;
            
            % --- FILE SAVE ---
            % Saves EVERY message to the file.
            if ~isempty(app.LogFileID) && app.LogFileID ~= -1
                fprintf(app.LogFileID, '%s\n', logEntry);
            end
        end

        function updateCOMPortList(app)
            try
                app.log('Scanning available COM ports ...');
                availablePorts = serialportlist("available");
    
                if ~isempty(availablePorts)
                    % if find COM
                    app.COMDropDown.Items = availablePorts;
                    app.COMDropDown.Value = availablePorts(1);  % default the first
                    app.ConnectButton.Enable = 'on';            % Enable Connect BTN
                    app.log(['Finish scan，Find Port: ' strjoin(availablePorts, ', ')]);
                else
                    % if no available port
                    app.COMDropDown.Items = {'Unavailable'};
                    app.COMDropDown.Value = 'Unavailable';
                    app.ConnectButton.Enable = 'off';           % Disable Connect BTN
                    app.log('No COM port find.');
                end
            catch ME
                app.log(['ERROR: ' ME.message]);
            end
        end
        
        % New wave
        function prepareForNewWave(app)
            app.log(sprintf('Prepare for Wave %d/%d ...', app.WaveInSessionCounter + 1, app.TotalWavesInSession));
            app.DataPointCounter = 0;
            
            % Pre-allocate Memory
            app.WaveformData = NaN(1, app.DataLength);
            app.WaveformData_V = NaN(1, app.DataLength);
            
            % UIAxes setup
            full_time_vector = (0:app.DataLength-1) / app.SamplingFreq;
            totalDuration = app.DataLength / app.SamplingFreq;
            cla(app.UIAxes);
            app.WaveformLine = plot(app.UIAxes, full_time_vector, app.WaveformData, 'r-');
            xlim(app.UIAxes, [0, totalDuration]);
            ylim(app.UIAxes, [0, 5]);
            app.UIAxes.XTick = linspace(0, totalDuration, 7);
            app.UIAxes.YTick = 0:5;
            xtickformat(app.UIAxes, '%d');
            xtickformat(app.UIAxes, '%d');
            xlabel(app.UIAxes, 'Time (\mus)');
            ylabel(app.UIAxes, 'Amplitude (V)');
            title(app.UIAxes, sprintf('Session #%d - Receiving %d/%d', ...
                app.SessionFolderCounter, app.WaveInSessionCounter + 1, app.TotalWavesInSession));
            grid(app.UIAxes, 'on');
        end

        % Save
        function saveCurrentWaveData(app)
            % If not exist foler, create
            sessionFolderPath = fullfile(app.SavePath, num2str(app.SessionFolderCounter));
            if ~exist(sessionFolderPath, 'dir'), mkdir(sessionFolderPath); end
            
            % File name
            baseFileName = sprintf('%d_%d', app.SessionFolderCounter, app.WaveInSessionCounter);
            txtFileName = fullfile(sessionFolderPath, [baseFileName, '.txt']);
            imgFileName = fullfile(sessionFolderPath, [baseFileName, '.png']);
            
            % Refresh before save
            % set(app.WaveformLine, 'YData', app.WaveformData);
            set(app.WaveformLine, 'YData', app.WaveformData_V);
            drawnow;

            % app.analyzeWaveform(app.UIAxes);
            
            % Save png
            exportgraphics(app.UIAxes, imgFileName);
            
            % Save txt
            try
                % Extract data value
                numPointsToSave = min(app.DataPointCounter, app.DataLength);
                if app.DataPointCounter > app.DataLength
                    app.log(sprintf('WARNING: Received %d data points, but expected %d points. Ignored the needless.', ...
                        app.DataPointCounter, app.DataLength));
                end
                validData = app.WaveformData(1:numPointsToSave)';      % Transpose data
                
                % headerLine = sprintf('Sampling Freq: %g, Size: %d', app.SamplingFreq, app.DataLength);
                
                fileID = fopen(txtFileName, 'w');
                % fprintf(fileID, '%s\n', headerLine);
                fprintf(fileID, '%d\n', validData);
                fclose(fileID);
                
                app.log(sprintf('File saved: %s.txt and %s.png', baseFileName, baseFileName));
            catch ME
                app.log(['File save failed: ' ME.message]);
            end
        end

        % Send initialize info
        function SendCommand(app)
            if ~isempty(app.SerialPortObj) && isvalid(app.SerialPortObj)
                if app.stepXEditField.Value <= app.XEditField.Value && app.stepYEditField.Value <= app.YEditField.Value
                    commandToSend = app.XEditField.Value + "," + app.YEditField.Value + "," + ...
                        app.stepXEditField.Value + "," + app.stepYEditField.Value + "," + ...
                        app.SampleFreqDropDown.Value + "," + app.SampleSizeEditField.Value + "," + ...
                        app.SampleRateEditField.Value + "," + app.Mode;
                    if ~isempty(commandToSend)
                        writeline(app.SerialPortObj, commandToSend);
                        app.log(['Send: ' commandToSend]);
                    else
                        app.log('WARNING: Sending cannot be NULL.');
                    end
                else
                    app.log('WARNING: STEP is larger than TOTAL.');
                end
            else
                app.log('ERROR: Serial not connected.');
                uialert(app.UIFigure, 'Please connect Serial Port before sending.', 'Serial Unavailable');
            end
        end

        % function [peakAmps, peakLocs] = findPeaksCustom(~, data, minHeight, minDistance)
        %     initialAmps = [];
        %     initialLocs = [];
        % 
        %     n = length(data);
        %     if n < 3 
        %         return; 
        %     end
        % 
        %     for i = 2:(n-1)
        %         isHighterThanNeighbors = data(i) > data (i-1) && data(i) >= data(i+1);
        %         isAboveMinHeight = data(i) >= minHeight;
        %         if isHighterThanNeighbors && isAboveMinHeight
        %             initialAmps(end+1) = data(i);
        %             initialLocs(end+1) = i;
        %         end
        %     end
        % 
        % 
        % 
        %     if isempty(initialAmps)
        %         peakAmps = [];
        %         peakLocs = [];
        %         return;
        %     end
        % 
        %     [sortedAmps, sortOrder] = sort(initialAmps, 'descend');
        %     sortedLocs = initialLocs(sortOrder);
        %     finalAmps = [];
        %     finalLocs = [];
        %     isPeakDiscarded = false(size(sortedLocs));
        %     for i = 1:length(sortedLocs)
        %         if ~isPeakDiscarded(i)
        %             finalAmps(end+1) = sortedAmps(i);
        %             finalLocs(end+1) = sortedLocs(i);
        %             distances = abs(sortedLocs - sortedLocs(i));
        %             closePeaksIndices = distances < minDistance & distances > 0;
        %             isPeakDiscarded(closePeaksIndices) = true;
        %         end
        %     end
        %     [peakLocs, sortOrder] = sort(finalLocs, 'ascend');
        %     peakAmps = finalAmps(sortOrder);
        % end
        % 
        % function analyzeWaveform(app, axesHandle)
        %     try
        %         % Prepare data
        %         numPointsToAnalyze = min(app.DataPointCounter, app.DataLength);
        %         % waveData = app.WaveformData(1:numPointsToAnalyze);
        %         waveData = app.WaveformData_V(1:numPointsToAnalyze);
        % 
        %         if isempty(waveData) || all(isnan(waveData))
        %             app.log('[Analyze]: No Available Data.');
        %             return;
        %         end
        % 
        %         % call find peaks
        %         minPeakHeight = max(waveData) * app.ThresholdEditField.Value;
        %         minPeakDistance = round(app.DataLength * 0.2); 
        %         [peakAmps, peakLocs] = app.findPeaksCustom(waveData, minPeakHeight, minPeakDistance);
        % 
        %         % Check whether find 2 or not
        %         if numel(peakAmps) < 2
        %             app.log(sprintf('[Analyze]: Find %d waves，cannot processed.', numel(peakAmps)));
        %             return;
        %         end
        % 
        %         % Sort
        %         [sortedAmps, sortOrder] = sort(peakAmps, 'descend');
        %         sortedLocs = peakLocs(sortOrder);
        % 
        %         p1_amp = sortedAmps(1); % Hightest Amp
        %         p1_loc = sortedLocs(1); % Hightest Loc
        % 
        %         p2_amp = sortedAmps(2); % 2nd Hightest Amp
        %         p2_loc = sortedLocs(2); % 2nd Hightest Loc
        % 
        %         % Time of Flight and Amplitude Ratio
        %         timeOfFlight_us = abs(p1_loc - p2_loc) / app.SamplingFreq;
        %         amplitudeRatio = p2_amp / p1_amp;
        % 
        %         % Output to log
        %         analysisResult = sprintf('[Analyze]: ToF = %.2f us, AR = %.3f', timeOfFlight_us, amplitudeRatio);
        %         app.log(analysisResult);
        % 
        %         hold(axesHandle, 'on');
        %         time_p1 = (p1_loc - 1) / app.SamplingFreq;
        %         time_p2 = (p2_loc - 1) / app.SamplingFreq;
        % 
        %         scatter(axesHandle, [time_p1, time_p2], [p1_amp, p2_amp], 'bx', 'LineWidth', 1.5);
        %         % text(axesHandle, time_p1, p1_amp, sprintf(' (%.1f, %d)', time_p1, round(p1_amp)), 'VerticalAlignment', 'bottom', 'HorizontalAlignment', 'left', 'Color', 'blue');
        %         % text(axesHandle, time_p2, p2_amp, sprintf(' (%.1f, %d)', time_p2, round(p2_amp)), 'VerticalAlignment', 'bottom', 'HorizontalAlignment', 'left', 'Color', 'blue');
        %         text(axesHandle, time_p1, p1_amp, sprintf(' (%.1f, %.2f)', time_p1, p1_amp), 'VerticalAlignment', 'bottom', 'HorizontalAlignment', 'left', 'Color', 'blue');
        %         text(axesHandle, time_p2, p2_amp, sprintf(' (%.1f, %.2f)', time_p2, p2_amp), 'VerticalAlignment', 'bottom', 'HorizontalAlignment', 'left', 'Color', 'blue');
        % 
        % 
        %         x_lim = xlim(axesHandle);
        %         y_lim = ylim(axesHandle);
        %         text_x_pos = x_lim(2) * 0.98;
        %         text_y_pos = y_lim(2) * 0.95;
        % 
        %         resultText = {
        %             sprintf('ToF: %.2f us', timeOfFlight_us);
        %             sprintf('AR: %.3f', amplitudeRatio)
        %         };
        % 
        %         text(axesHandle, text_x_pos, text_y_pos, resultText, 'HorizontalAlignment', 'right', 'VerticalAlignment', 'top', 'BackgroundColor', 'white', 'EdgeColor', 'black');
        %         hold(axesHandle, 'off');
        % 
        %     catch ME
        %         app.log(['[Analyze] ERROR: ' ME.message]);
        %     end
        % end

        function updateToFPlot(app)
            numSessions = length(app.ToFData);
            if numSessions == 0, return; end
            
            x_means = 1:numSessions;
            y_means = zeros(1, numSessions);
            % y_stds = zeros(1, numSessions);
            
            all_x_points = [];
            all_y_points = [];
            
            for i = 1:numSessions
                sessionData = app.ToFData{i};
                if ~isempty(sessionData)
                    y_means(i) = mean(sessionData);
                    % y_stds(i) = std(sessionData);
                    
                    % Scatter
                    all_x_points = [all_x_points, repmat(i, 1, length(sessionData))];
                    all_y_points = [all_y_points, sessionData];
                else
                    y_means(i) = NaN; % if no data in session
                    % y_stds(i) = NaN;
                end
            end
            
            app.ToFMeanData = y_means;
            % app.ToFStdData = y_stds;
            % y_stds(y_stds == 0) = 0.001; % This forces the point to be visible
            
            % Error Bar
            % set(app.ToFPlot_ErrorBar, 'XData', x_means, 'YData', y_means, 'YNegativeDelta', y_stds, 'YPositiveDelta', y_stds, 'Visible', 'on');
            % set(app.ToFPlot_AllPoints, 'Visible', 'off');
            % set(app.ToFPlot_MeanLine, 'Visible', 'off');
            
            % Scatter + Mean Line
            set(app.ToFPlot_AllPoints, 'XData', all_x_points, 'YData', all_y_points, 'Visible', 'on');
            set(app.ToFPlot_MeanLine, 'XData', x_means, 'YData', y_means, 'Visible', 'on');
            % set(app.ToFPlot_ErrorBar, 'Visible', 'off');
            
            currentSession = app.SessionFolderCounter;
            page = floor((currentSession - 1) / app.XAxisWindow);
            x_min = page * app.XAxisWindow + 1;
            x_max = (page + 1) * app.XAxisWindow;
            xlim(app.UIAxes, [x_min - 0.5, x_max + 0.5]);
            xticks(app.UIAxes, x_min:4:x_max); % Set a tick mark every 5 sessions
            
            % if numSessions > 0
            %     xlim(app.UIAxes, [0.5, numSessions + 0.5]);
            % end
            if any(~isnan(y_means))
                % min_val = min(y_means - y_stds, [], 'omitnan');
                % max_val = max(y_means + y_stds, [], 'omitnan');
                min_val = min(all_y_points);
                max_val = max(all_y_points);
                padding = (max_val - min_val) * 0.1 + 5; % 10% padding + 5us minimum
                % ylim(app.UIAxes, [min_val - padding, max_val + padding]);
                y_limit_min = min_val - padding;
                y_limit_max = max_val + padding;
                ylim(app.UIAxes, [y_limit_min, y_limit_max]);

                tick_interval = 100;
                tick_start = ceil(y_limit_min / tick_interval) * tick_interval; % Find first tick inside range
                tick_end = floor(y_limit_max / tick_interval) * tick_interval;   % Find last tick inside range
                yticks(app.UIAxes, tick_start:tick_interval:tick_end);
            end
            
            drawnow('limitrate');
        end
    end
    

    % Callbacks that handle component events
    methods (Access = private)

        % Code that executes after component creation
        function startupFcn(app)
            % Initialize
            app.ToFData = {};
            app.ToFMeanData = [];
            app.ToFStdData = []; 

            cla(app.UIAxes);
            hold(app.UIAxes, 'on');
            grid(app.UIAxes, 'on');

            % Error Bar
            % app.ToFPlot_ErrorBar = errorbar(app.UIAxes, NaN, NaN, NaN, 'b-o', 'LineWidth', 1.5, 'MarkerFaceColor', 'b', 'CapSize', 10);
            % Scatter
            app.ToFPlot_AllPoints = plot(app.UIAxes, NaN, NaN, 'b.', 'MarkerSize', 10, 'Visible', 'off');
            app.ToFPlot_MeanLine = plot(app.UIAxes, NaN, NaN, 'r.', 'LineWidth', 1.5, 'MarkerFaceColor', 'r', 'MarkerSize', 12, 'Visible', 'off');

            hold(app.UIAxes, 'off');
            app.UIAxes.XTickMode = 'auto';
            app.UIAxes.YTickMode = 'auto';
            title(app.UIAxes, 'Ready to Receive Data');

            app.IsReceiving = false;
            app.StartReceivingButton.Enable = 'off';
            app.StatusLamp.Color = [0.8, 0.8, 0.8];     % Grey
            app.SessionFolderCounter = 1;               % Folder counter start from 1
            app.ParserState = "WaitingForConfirm";       % Start State: WaitingForConfirm, that is Freq, Size, and Rate
            app.ConfirmCounter = 0;                      % ConfirmCounter set to 0

            % Default folder path
            defaultPath = fullfile(pwd, 'waves');
            app.SavePath = defaultPath;
            app.SavedFolderEditField.Value = defaultPath;
            if ~exist(defaultPath, 'dir')
                mkdir(defaultPath);
                app.log(['Create default folder: ' defaultPath]);
            end

            % Open the log file in append mode.
            logFileName = fullfile(app.SavePath, "log_" + string(datetime('now','TimeZone','local','Format','d_MMM_y_HH_mm_Z')) + ".txt");
            app.CurrentLogFilePath = logFileName;
            app.LogFileID = fopen(logFileName, 'a');
            if app.LogFileID == -1
                uialert(app.UIFigure, 'Could not open log file for writing.', 'File Error');
                app.LogFileID = [];
            end
            app.log('App start, trying connecting to COM');

            % Find available COM
            app.updateCOMPortList();
        end

        % Button pushed function: ConnectButton
        function ConnectButtonPushed(app, event)
            if strcmp(app.ConnectButton.Text, 'Connect')
                if strcmp(app.COMDropDown.Value, 'Unavailable')
                    app.log('ERROR: No available COM port.');
                    return;
                end
                
                try
                    app.log(['Connecting ' app.COMDropDown.Value '...']);
                    % Create serial port object, baud rate 115200
                    app.SerialPortObj = serialport(app.COMDropDown.Value, 115200); 
                    % Terminator "CR/LF"
                    configureTerminator(app.SerialPortObj, "CR/LF");
                    % Show VCP received in TextArea
                    configureCallback(app.SerialPortObj, "terminator", @app.serialDataCallback);

                    % Update UI
                    app.ConnectButton.Text = 'Disconnect';
                    app.StatusLamp.Color = [1.0, 0.84, 0.0];    % Yellow: connected
                    app.StartReceivingButton.Enable = 'on';
                    app.COMDropDown.Enable = 'off';
                    app.log(['Connected to ' app.COMDropDown.Value '. Serial Monitor Active.']);
                catch ME
                    app.log(['Connection Failure: ' ME.message]);
                    uialert(app.UIFigure, ['Cannot connect to COM port: ' ME.message], 'Connection Error');
                end
                
            else % if button lable is "Disconect"
                app.stopReceiving(); % Call function
            end
        end

        % Button pushed function: StartReceivingButton
        function StartReceivingButtonPushed(app, event)
            if ~app.IsReceiving % not receiving
                % --- Start ---
                app.IsReceiving = true;
                app.StartReceivingButton.Text = 'Stop Parser';
                app.StartReceivingButton.BackgroundColor = [1.0, 0.6, 0.6]; % Red
                app.StatusLamp.Color = [0.0, 1.0, 0.0];         % Green: receiving
                
                % Disable edit field and buttons
                app.SampleSizeEditField.Enable = 'off';
                app.SampleFreqDropDown.Enable = 'off';
                app.SampleRateEditField.Enable = "off";
                app.YEditField.Enable = "off";
                app.XEditField.Enable = "off";
                app.stepYEditField.Enable = "off";
                app.stepXEditField.Enable = "off";
                app.ConnectButton.Enable = 'off';
                app.BrowseButton.Enable = 'off';
                
                % Reset Parser
                app.ParserState = "WaitingForConfirm";
                app.ConfirmCounter = 0;
                app.WaveInSessionCounter = 0;
                % cla(app.UIAxes);  
                title(app.UIAxes, 'Waiting for Confirm...');

                flush(app.SerialPortObj);

                configureCallback(app.SerialPortObj, "terminator", @app.serialDataCallback);
                app.log('Parser start，waiting C: confirm info...');

                % Send command, freq, size, and rate
                app.SendCommand();
            else
                % --- Stop ---
                app.IsReceiving = false;
                app.StartReceivingButton.Text = 'Start Parser';
                app.StartReceivingButton.BackgroundColor = [0.94, 0.94, 0.94];
                app.StatusLamp.Color = [1.0, 0.84, 0.0];        % Return to Yellow: connected
                app.log('Parser stopped, back to Serial Monitor Mode.');
                
                % Enable UI
                app.SampleSizeEditField.Enable = 'on';
                app.SampleFreqDropDown.Enable = 'on';
                app.SampleRateEditField.Enable = "on";
                app.YEditField.Enable = "on";
                app.XEditField.Enable = "on";
                app.stepYEditField.Enable = "on";
                app.stepXEditField.Enable = "on";
                app.ConnectButton.Enable = 'on';
                app.BrowseButton.Enable = 'on';

                % Stop callback
                if ~isempty(app.SerialPortObj) && isvalid(app.SerialPortObj)
                    configureCallback(app.SerialPortObj, "off");
                end
                app.log('User stop receiving.');
            end
        end

        % Button pushed function: BrowseButton
        function BrowseButtonPushed(app, event)
            % uigetdir, open a dialog
            folderName = uigetdir(pwd, 'Please select a folder');
            % if not cancel
            if folderName ~= 0
                if strcmp(folderName, app.SavePath)
                    app.log('Selected path is the same as the current path. No changes made.');
                    return; % Path is the same, do nothing
                end
                
                oldLogPath = app.CurrentLogFilePath;
                if ~isempty(app.LogFileID) && app.LogFileID ~= -1
                    fclose(app.LogFileID);
                end
                if ~isempty(oldLogPath) && exist(oldLogPath, 'file')
                    try
                        delete(oldLogPath);
                    catch ME
                        uialert(app.UIFigure, ME.message, 'Warning');
                    end
                end

                % update ui
                app.SavePath = folderName;
                app.SavedFolderEditField.Value = folderName; % Show directory 
                % generate new log file
                newLogFileName = fullfile(app.SavePath, "log_" + string(datetime('now','TimeZone','local','Format','d_MMM_y_HH_mm_Z')) + ".txt");
                app.LogFileID = fopen(newLogFileName, 'a');
                if app.LogFileID == -1
                    uialert(app.UIFigure, 'Could not open new log file for writing.', 'File Error');
                    app.LogFileID = [];
                    app.CurrentLogFilePath = ''; % Clear the path if opening failed
                else
                    % 6. Store the new log file's full path
                    app.CurrentLogFilePath = newLogFileName;
                    app.log(['Created new log file at: ' newLogFileName]);
                end
            end
        end

        % Close request function: UIFigure
        function UIFigureCloseRequest(app, event)
            % Ensure COM clean
            if ~isempty(app.SerialPortObj)
                clear app.SerialPortObj;
            end

             % Close the log file
            if ~isempty(app.LogFileID) && app.LogFileID ~= -1
                fclose(app.LogFileID);
            end

            delete(app);
        end

        % Button pushed function: RefreshButton
        function RefreshButtonPushed(app, event)
            
            app.updateCOMPortList();
        end

        % Selection changed function: ButtonGroup
        function ButtonGroupSelectionChanged(app, event)
            selectedButton = event.NewValue;
            selectedText = selectedButton.Text;
            switch selectedText
                case 'Stream'
                    app.Mode = "S";
                    app.log('Select wave streaming mode.');
                case 'ToF'
                    app.Mode = "T";
                    app.log('Select ToF checking mode.');
                case 'SD'
                    app.Mode = "D";
                    app.log('Select only SD card saving mode.');
            end
        end
    end

    % Component initialization
    methods (Access = private)

        % Create UIFigure and components
        function createComponents(app)

            % Create UIFigure and hide until all components are created
            app.UIFigure = uifigure('Visible', 'off');
            app.UIFigure.Position = [100 100 1012 551];
            app.UIFigure.Name = 'MATLAB App';
            app.UIFigure.CloseRequestFcn = createCallbackFcn(app, @UIFigureCloseRequest, true);

            % Create SettingsPanel
            app.SettingsPanel = uipanel(app.UIFigure);
            app.SettingsPanel.Title = 'Settings';
            app.SettingsPanel.Position = [1 1 246 551];

            % Create COMDropDownLabel
            app.COMDropDownLabel = uilabel(app.SettingsPanel);
            app.COMDropDownLabel.HorizontalAlignment = 'right';
            app.COMDropDownLabel.Position = [9 499 33 22];
            app.COMDropDownLabel.Text = 'COM';

            % Create COMDropDown
            app.COMDropDown = uidropdown(app.SettingsPanel);
            app.COMDropDown.Items = {};
            app.COMDropDown.Position = [57 499 66 22];
            app.COMDropDown.Value = {};

            % Create SampleSizepointsEditFieldLabel
            app.SampleSizepointsEditFieldLabel = uilabel(app.SettingsPanel);
            app.SampleSizepointsEditFieldLabel.HorizontalAlignment = 'right';
            app.SampleSizepointsEditFieldLabel.Position = [9 370 116 22];
            app.SampleSizepointsEditFieldLabel.Text = 'Sample Size (points)';

            % Create SampleSizeEditField
            app.SampleSizeEditField = uieditfield(app.SettingsPanel, 'numeric');
            app.SampleSizeEditField.Limits = [1000 20000];
            app.SampleSizeEditField.ValueDisplayFormat = '%.0f';
            app.SampleSizeEditField.Position = [136 370 96 22];
            app.SampleSizeEditField.Value = 3000;

            % Create SaveatEditFieldLabel
            app.SaveatEditFieldLabel = uilabel(app.SettingsPanel);
            app.SaveatEditFieldLabel.HorizontalAlignment = 'right';
            app.SaveatEditFieldLabel.Position = [9 432 46 22];
            app.SaveatEditFieldLabel.Text = 'Save at';

            % Create SavedFolderEditField
            app.SavedFolderEditField = uieditfield(app.SettingsPanel, 'text');
            app.SavedFolderEditField.Editable = 'off';
            app.SavedFolderEditField.Position = [70 432 128 22];

            % Create ConnectButton
            app.ConnectButton = uibutton(app.SettingsPanel, 'push');
            app.ConnectButton.ButtonPushedFcn = createCallbackFcn(app, @ConnectButtonPushed, true);
            app.ConnectButton.Position = [136 464 96 22];
            app.ConnectButton.Text = 'Connect';

            % Create StartReceivingButton
            app.StartReceivingButton = uibutton(app.SettingsPanel, 'push');
            app.StartReceivingButton.ButtonPushedFcn = createCallbackFcn(app, @StartReceivingButtonPushed, true);
            app.StartReceivingButton.Position = [136 238 96 22];
            app.StartReceivingButton.Text = 'Start';

            % Create BrowseButton
            app.BrowseButton = uibutton(app.SettingsPanel, 'push');
            app.BrowseButton.ButtonPushedFcn = createCallbackFcn(app, @BrowseButtonPushed, true);
            app.BrowseButton.Position = [208 432 24 22];
            app.BrowseButton.Text = '...';

            % Create StatusLamp
            app.StatusLamp = uilamp(app.SettingsPanel);
            app.StatusLamp.Position = [16 465 20 20];
            app.StatusLamp.Color = [0.8 0.8 0.8];

            % Create RefreshButton
            app.RefreshButton = uibutton(app.SettingsPanel, 'push');
            app.RefreshButton.ButtonPushedFcn = createCallbackFcn(app, @RefreshButtonPushed, true);
            app.RefreshButton.Position = [136 499 96 22];
            app.RefreshButton.Text = 'Refresh';

            % Create InfoTextArea
            app.InfoTextArea = uitextarea(app.SettingsPanel);
            app.InfoTextArea.Editable = 'off';
            app.InfoTextArea.Position = [14 9 220 180];

            % Create SampleRatetimesEditFieldLabel
            app.SampleRatetimesEditFieldLabel = uilabel(app.SettingsPanel);
            app.SampleRatetimesEditFieldLabel.HorizontalAlignment = 'right';
            app.SampleRatetimesEditFieldLabel.Position = [9 340 114 22];
            app.SampleRatetimesEditFieldLabel.Text = 'Sample Rate (times)';

            % Create SampleRateEditField
            app.SampleRateEditField = uieditfield(app.SettingsPanel, 'numeric');
            app.SampleRateEditField.Limits = [1 300];
            app.SampleRateEditField.ValueDisplayFormat = '%.0f';
            app.SampleRateEditField.Position = [136 340 96 22];
            app.SampleRateEditField.Value = 1;

            % Create XinchEditFieldLabel
            app.XinchEditFieldLabel = uilabel(app.SettingsPanel);
            app.XinchEditFieldLabel.HorizontalAlignment = 'right';
            app.XinchEditFieldLabel.Position = [9 307 46 22];
            app.XinchEditFieldLabel.Text = 'X (inch)';

            % Create XEditField
            app.XEditField = uieditfield(app.SettingsPanel, 'numeric');
            app.XEditField.Limits = [0 Inf];
            app.XEditField.ValueDisplayFormat = '%.1f';
            app.XEditField.Position = [70 307 53 22];

            % Create YinchEditFieldLabel
            app.YinchEditFieldLabel = uilabel(app.SettingsPanel);
            app.YinchEditFieldLabel.HorizontalAlignment = 'right';
            app.YinchEditFieldLabel.Position = [9 273 46 22];
            app.YinchEditFieldLabel.Text = 'Y (inch)';

            % Create YEditField
            app.YEditField = uieditfield(app.SettingsPanel, 'numeric');
            app.YEditField.Limits = [0 Inf];
            app.YEditField.ValueDisplayFormat = '%.1f';
            app.YEditField.Position = [70 273 53 22];

            % Create stepXEditFieldLabel
            app.stepXEditFieldLabel = uilabel(app.SettingsPanel);
            app.stepXEditFieldLabel.HorizontalAlignment = 'right';
            app.stepXEditFieldLabel.Position = [136 307 36 22];
            app.stepXEditFieldLabel.Text = 'stepX';

            % Create stepXEditField
            app.stepXEditField = uieditfield(app.SettingsPanel, 'numeric');
            app.stepXEditField.Limits = [0 Inf];
            app.stepXEditField.ValueDisplayFormat = '%.3f';
            app.stepXEditField.Position = [187 307 45 22];

            % Create stepYEditFieldLabel
            app.stepYEditFieldLabel = uilabel(app.SettingsPanel);
            app.stepYEditFieldLabel.HorizontalAlignment = 'right';
            app.stepYEditFieldLabel.Position = [136 273 36 22];
            app.stepYEditFieldLabel.Text = 'stepY';

            % Create stepYEditField
            app.stepYEditField = uieditfield(app.SettingsPanel, 'numeric');
            app.stepYEditField.Limits = [0 Inf];
            app.stepYEditField.ValueDisplayFormat = '%.1f';
            app.stepYEditField.Position = [187 273 45 22];

            % Create SampleFreqMHzDropDownLabel
            app.SampleFreqMHzDropDownLabel = uilabel(app.SettingsPanel);
            app.SampleFreqMHzDropDownLabel.HorizontalAlignment = 'right';
            app.SampleFreqMHzDropDownLabel.Position = [9 400 114 22];
            app.SampleFreqMHzDropDownLabel.Text = 'Sample Freq. (MHz)';

            % Create SampleFreqDropDown
            app.SampleFreqDropDown = uidropdown(app.SettingsPanel);
            app.SampleFreqDropDown.Items = {'1', '2', '4', '8'};
            app.SampleFreqDropDown.Position = [136 400 96 22];
            app.SampleFreqDropDown.Value = '2';

            % Create ThresholdEditFieldLabel
            app.ThresholdEditFieldLabel = uilabel(app.SettingsPanel);
            app.ThresholdEditFieldLabel.HorizontalAlignment = 'right';
            app.ThresholdEditFieldLabel.Position = [9 238 58 22];
            app.ThresholdEditFieldLabel.Text = 'Threshold';

            % Create ThresholdEditField
            app.ThresholdEditField = uieditfield(app.SettingsPanel, 'numeric');
            app.ThresholdEditField.Limits = [0 1];
            app.ThresholdEditField.Position = [79 238 44 22];
            app.ThresholdEditField.Value = 0.4;

            % Create ButtonGroup
            app.ButtonGroup = uibuttongroup(app.SettingsPanel);
            app.ButtonGroup.SelectionChangedFcn = createCallbackFcn(app, @ButtonGroupSelectionChanged, true);
            app.ButtonGroup.BorderColor = [0.9412 0.9412 0.9412];
            app.ButtonGroup.HighlightColor = [0.9412 0.9412 0.9412];
            app.ButtonGroup.Position = [9 198 223 30];

            % Create ToFButton
            app.ToFButton = uiradiobutton(app.ButtonGroup);
            app.ToFButton.Text = 'ToF';
            app.ToFButton.Position = [89 5 45 22];
            app.ToFButton.Value = true;

            % Create StreamButton
            app.StreamButton = uiradiobutton(app.ButtonGroup);
            app.StreamButton.Text = 'Stream';
            app.StreamButton.Position = [5 5 66 22];

            % Create SDButton
            app.SDButton = uiradiobutton(app.ButtonGroup);
            app.SDButton.Text = 'SD';
            app.SDButton.Position = [162 5 45 22];

            % Create Panel_2
            app.Panel_2 = uipanel(app.UIFigure);
            app.Panel_2.Position = [246 1 767 551];

            % Create UIAxes
            app.UIAxes = uiaxes(app.Panel_2);
            app.UIAxes.YLim = [0 5];
            app.UIAxes.XTick = [];
            app.UIAxes.YTick = [];
            app.UIAxes.Position = [9 9 749 532];

            % Show the figure after all components are created
            app.UIFigure.Visible = 'on';
        end
    end

    % App creation and deletion
    methods (Access = public)

        % Construct app
        function app = WaveCheck

            % Create UIFigure and components
            createComponents(app)

            % Register the app with App Designer
            registerApp(app, app.UIFigure)

            % Execute the startup function
            runStartupFcn(app, @startupFcn)

            if nargout == 0
                clear app
            end
        end

        % Code that executes before app deletion
        function delete(app)

            % Delete UIFigure when app is deleted
            delete(app.UIFigure)
        end
    end
end