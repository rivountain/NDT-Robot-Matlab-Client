clc;clear;
%% Robot Control & Live Plotting Test
% Setup
host = '192.168.0.199';
% Add the current directory to the Python search path
if count(py.sys.path, pwd) == 0
    insert(py.sys.path, int32(0), pwd);
end

try
    py.importlib.import_module('robot_client');
    fprintf('Success! MATLAB sees robot_client.py\n');
catch ME
    fprintf('Error: MATLAB cannot find your Python file. Check your path.\n');
    disp(ME.message);
end

figure('Name', 'Robot Live Data', 'Color', 'w');
hPlot = plot(nan, 'LineWidth', 2, 'Color', [0 0.5 0.8]);
grid on; title('Live Sensor Waveform'); xlabel('Sample #'); ylabel('Amplitude');

try
    %% Test 1: Stepper Control (Lower)
    fprintf('Lowering sensor...\n');
    py.robot_client.move_stepper(host, 'lower');
    pause(5);
    
    %% Test 2: Sample and Plot
    fprintf('Capturing sample...\n');
    % Call python function and convert result to MATLAB double array
    py_data = py.robot_client.sample_sensor(host);
    waveform = double(py_data); 
    
    % Update Plot
    set(hPlot, 'YData', waveform, 'XData', 1:length(waveform));
    axis tight;
    drawnow;
    disp('Sample captured and plotted successfully.\n');
    
    %% Test 3: Robot Movement (Drive)
    fprintf('Testing drive (Forward 0.1 m/s)...\n');
    py.robot_client.drive_robot(host, 0.5, 0.0);
    pause(1);
    
    fprintf('Stopping robot...\n');
    py.robot_client.drive_robot(host, 0.0, 0.0);
    
    %% Test 4: Stepper Control (Raise)
    fprintf('Raising sensor...\n');
    py.robot_client.move_stepper(host, 'raise');

catch ME
    fprintf('Error: %s\n', ME.message);
end