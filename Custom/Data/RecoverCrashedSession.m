function RecoverCrashedSession(dataFile)
% RECOVERCRASHEDSESSION  Run the usual end-of-session saving for a session that crashed.
%
%   1. Restart MATLAB and Bpod (connected to the state machine, not emulator mode).
%      Do not start a protocol.
%   2. RecoverCrashedSession              pick the file (the newest session is preselected)
%      RecoverCrashedSession(dataFile)    or give the full path of the local .mat file
%
% Loads the local .mat file back into BpodSystem and TaskParameters, redraws the session figure, and
% calls the same functions as pressing Stop: metadata questions, .mat and figures to the server,
% database entries. A summary of what did and did not arrive is printed at the end.
%
% - The crashed file is first copied to "Session Data\Crash backups". The copy is never overwritten.
% - The protocol saves each trial before it computes that trial's outcome, so the last trial in a
%   crashed file has no outcome yet. It is filled in with the protocol's updateCustomDataFields.
% - Safe to run again if a step failed: metadata already entered is reused, and database rows that
%   already exist are not written twice.
% - The session figure and the last trial's outcome are only rebuilt for DetectionConfidence.

global BpodSystem
global TaskParameters

%% Check that Bpod is ready
if isempty(BpodSystem)
    error('RecoverCrashedSession:noBpod', 'Start Bpod first, then run RecoverCrashedSession again.');
end
if BpodSystem.EmulatorMode
    error('RecoverCrashedSession:emulator', ...
        'Bpod is in emulator mode, in which the saving functions do nothing. Restart Bpod with the state machine connected.');
end
if BpodSystem.Status.BeingUsed
    error('RecoverCrashedSession:running', 'A protocol is running. Stop it first.');
end

%% Choose and load the crashed session
if nargin < 1 || isempty(dataFile)
    dataFile = chooseDataFile(BpodSystem.Path.DataFolder);
    if isempty(dataFile)
        disp('No file chosen. Nothing was changed.');
        return
    end
end
[localFolder, sessionName, ext] = fileparts(dataFile);
nameParts = regexp(sessionName, '^(.+)_([^_]+)_(\d{8}_\d{6})$', 'tokens', 'once');
if isempty(nameParts)
    error('RecoverCrashedSession:name', '"%s" is not named Subject_Protocol_yyyymmdd_HHMMSS.', sessionName);
end
protocolName = nameParts{2};
timestamp = nameParts{3};

try
    loaded = load(dataFile, 'SessionData');
    SessionData = loaded.SessionData;
catch loadError
    error('RecoverCrashedSession:load', ...
        'Cannot read SessionData from %s (%s). The crash may have interrupted the save. Nothing was changed.', ...
        dataFile, loadError.message);
end
if ~isfield(SessionData, 'Custom') || ~isfield(SessionData, 'Info') || ~isfield(SessionData, 'SettingsFile') ...
        || ~isfield(SessionData, 'nTrials') || ~isfield(SessionData.SettingsFile, 'GUI')
    error('RecoverCrashedSession:incomplete', '%s has no complete trial data. Nothing was changed.', dataFile);
end

subject = char(SessionData.Info.Subject);
fprintf('\nRecovering %s: rat %s, %d trials\n', sessionName, subject, SessionData.nTrials);

protocolFolder = fullfile(BpodSystem.Path.ProtocolFolder, protocolName);
if ~isfolder(protocolFolder)
    error('RecoverCrashedSession:protocol', 'Protocol folder not found: %s', protocolFolder);
end
serverRoot = OttLabDataServerFolderPath();
if ~isfolder(serverRoot)
    error('RecoverCrashedSession:server', 'Cannot reach the server (%s). Nothing was changed.', serverRoot);
end
sessionFolder = fullfile(serverRoot, subject, 'bpod_session', timestamp);
graphFolder = fullfile(serverRoot, subject, 'bpod_graph');

if isfile(fullfile(sessionFolder, [sessionName ext]))
    answer = questdlg(sprintf('%s is already on the server. Continue and overwrite it there?', sessionName), ...
        'Session already on server', 'Continue', 'Cancel', 'Cancel');
    if ~strcmp(answer, 'Continue')
        disp('Cancelled. Nothing was changed.');
        return
    end
end

%% Back up the only copy before anything writes to it
backupFolder = fullfile(localFolder, 'Crash backups');
backupFile = fullfile(backupFolder, [sessionName '_crash' ext]);
if ~isfile(backupFile)
    if ~isfolder(backupFolder)
        mkdir(backupFolder);
    end
    [copied, message] = copyfile(dataFile, backupFile);
    if ~copied
        error('RecoverCrashedSession:backup', 'Could not back up the crashed file: %s. Nothing was changed.', message);
    end
end
fprintf('-> Untouched copy of the crashed file: %s\n', backupFile);

%% Put Bpod back in the state it had when the session was running
originalFolder = cd(protocolFolder); % SaveAnalysisFigureToFileServer looks for Analysis.m in the current folder
addpath(protocolFolder);
originalFigures = BpodSystem.ProtocolFigures;
restoreBpod = onCleanup(@() cleanUp(originalFolder, protocolFolder, originalFigures));

BpodSystem.Data = SessionData;
BpodSystem.Path.CurrentDataFile = dataFile;
BpodSystem.GUIData.ProtocolName = protocolName;
BpodSystem.GUIData.SubjectName = subject;
TaskParameters = SessionData.SettingsFile;

notes = {};
if strcmp(protocolName, 'DetectionConfidence')
    try
        openOutcomeFigure();
        notes = [notes, completeLastTrial()];
        drawOutcomeFigure();
    catch figureError
        BpodSystem.GUIHandles.OutcomePlot = struct(); % so that no half-drawn figure is saved
        notes{end+1} = ['Session figure could not be redrawn: ' figureError.message];
    end
else
    BpodSystem.GUIHandles.OutcomePlot = struct();
    notes{end+1} = ['Session figure and last trial outcome are not rebuilt for ' protocolName '.'];
end

%% The usual saving, in the order used by RunProtocol('Stop')
if isfield(BpodSystem.Data.Custom, 'SessionMeta')
    disp('-> Session metadata was already entered and is reused.');
else
    runStep(@WriteSessionMetaToBpodSessionData);
end
runStep(@SaveBpodSessionData);
runStep(@SaveSessionDataToFileServer);
runStep(@SaveSessionFigureToFileServer);
runStep(@SavePhotometryFiguresToFileServer);
runStep(@SaveAnalysisFigureToFileServer);

% Database: {table, condition that identifies this session's row, function that writes it}
databaseSteps = {
    'bpod_experiment', sprintf('experiment_id = ''%s''', sessionName), @WriteSessionDataInfoToExperimentTable
    'husbandry_log', husbandryCondition(SessionData.Info), @WriteToHusbandryLog};
if isSwitchedOn('Photometry')
    databaseSteps(end+1, :) = {'photometry_experiment', ...
        sprintf('bpod_experiment_id = ''%s''', sessionName), @WritePhotometryDataToDatabase};
end
if isSwitchedOn('EphysSession')
    databaseSteps(end+1, :) = {'ephys_experiment', ...
        sprintf('bpod_experiment_id = ''%s''', [sessionName ext]), @WriteEphysDataToDatabase};
end
for iStep = 1:size(databaseSteps, 1)
    [tableName, condition, writeFunction] = databaseSteps{iStep, :};
    switch rowStatus(tableName, condition)
        case 'missing'
            runStep(writeFunction);
        case 'present'
            fprintf('-> %s already has this session, not written again.\n', tableName);
        otherwise
            fprintf('Warning: could not check %s, so nothing was written to it (avoids duplicates).\n', tableName);
    end
end

csvScript = fullfile(protocolFolder, 'SaveCustomDataAndParamsCSV.m');
if isfile(csvScript)
    runStep(@() run(csvScript));
else
    notes{end+1} = 'No custom data .csv: this protocol has no SaveCustomDataAndParamsCSV.m.';
end

%% The saving functions only print their errors, so check what actually arrived
fprintf('\n----- Recovery of %s -----\n', sessionName);
localInfo = dir(dataFile);
serverInfo = dir(fullfile(sessionFolder, [sessionName ext]));
allArrived = report('.mat file on server', ~isempty(serverInfo) && serverInfo.bytes == localInfo.bytes);
for suffix = {'', '_Analysis'}
    figureFile = [sessionName suffix{1} '.png'];
    arrived = isfile(fullfile(sessionFolder, figureFile)) && isfile(fullfile(graphFolder, figureFile));
    allArrived = report([figureFile ' on server'], arrived) && allArrived;
end
for iStep = 1:size(databaseSteps, 1)
    arrived = strcmp(rowStatus(databaseSteps{iStep, 1:2}), 'present');
    allArrived = report([databaseSteps{iStep, 1} ' database entry'], arrived) && allArrived;
end
for iNote = 1:numel(notes)
    fprintf('Note: %s\n', notes{iNote});
end
fprintf('Server folder: %s\n', sessionFolder);
if ~allArrived
    disp('Some items are missing, see the messages above. You can fix the cause and run this again.');
end
end


function dataFile = chooseDataFile(dataFolder)
% File dialog with the most recently written session file preselected
files = dir(fullfile(dataFolder, '**', 'Session Data', '*.mat'));
startPath = dataFolder;
if ~isempty(files)
    [~, newest] = max([files.datenum]);
    startPath = fullfile(files(newest).folder, files(newest).name);
end
[name, folder] = uigetfile('*.mat', 'Choose the session that crashed', startPath);
if isequal(name, 0)
    dataFile = '';
else
    dataFile = fullfile(folder, name);
end
end


function openOutcomeFigure()
% Same figure and axes as in DetectionConfidence.m
global BpodSystem
global TaskParameters
BpodSystem.ProtocolFigures = struct();
BpodSystem.ProtocolFigures.SideOutcomePlotFig = figure('Position', TaskParameters.Figures.OutcomePlot.Position, ...
    'name', 'Outcome plot', 'numbertitle', 'off', 'MenuBar', 'none', 'Resize', 'off');
BpodSystem.ProtocolFigures.ParameterGUI.Position = TaskParameters.Figures.ParameterGUI.Position;
BpodSystem.GUIHandles.OutcomePlot = struct();
BpodSystem.GUIHandles.OutcomePlot.HandleOutcome = axes('Position', [.05 .08 .9 .45]);
axesNames = {'HandlePsycAud', 'HandleTrialRate', 'HandleFix', 'HandleST', 'HandleFeedback', 'HandleVevaiometric'};
for k = 1:numel(axesNames)
    BpodSystem.GUIHandles.OutcomePlot.(axesNames{k}) = axes('Position', [(k+1)*.05 + k*.08, .62, .1, .3], 'Visible', 'off');
end
end


function notes = completeLastTrial()
% Compute the outcome of the last saved trial, which the crash prevented
global BpodSystem
global TaskParameters
notes = {};
nTrials = BpodSystem.Data.nTrials;
nOutcomes = numel(BpodSystem.Data.Custom.TrialData.ResponseCorrect);
if nOutcomes >= nTrials
    return
end
if nOutcomes < nTrials - 1
    notes{end+1} = sprintf('Only %d of %d trials have an outcome. Left as they are.', nOutcomes, nTrials);
    return
end
dataBefore = BpodSystem.Data;
parametersBefore = TaskParameters;
try
    updateCustomDataFields(nTrials);
    notes{end+1} = sprintf('Outcome of the last trial (%d) was computed from its raw events.', nTrials);
catch updateError
    BpodSystem.Data = dataBefore;
    TaskParameters = parametersBefore;
    notes{end+1} = sprintf('Trial %d has no outcome, updateCustomDataFields failed: %s', nTrials, updateError.message);
end
end


function drawOutcomeFigure()
% MainPlot expects to be called after every trial, with the next trial already prepared. Give it that
% state for a single call, then put the data back so that nothing made up for the plot is saved.
global BpodSystem
dataBefore = BpodSystem.Data;
restoreData = onCleanup(@() setData(dataBefore));

trialData = BpodSystem.Data.Custom.TrialData;
lastTrial = min(numel(trialData.ResponseCorrect), BpodSystem.Data.nTrials);
if lastTrial < 1
    error('no trial has an outcome');
end
if numel(trialData.NoiseVolumeRescaled) < lastTrial + 1
    BpodSystem.Data.Custom.TrialData.NoiseVolumeRescaled(lastTrial + 1) = NaN; % hides the next-trial marker
end
BpodSystem.Data.TrialStartTimestamp = BpodSystem.Data.TrialStartTimestamp(1:lastTrial);

MainPlot(BpodSystem.GUIHandles.OutcomePlot, 'init');
if lastTrial > 1 % MainPlot adds one point per call to the count of started trials
    BpodSystem.GUIHandles.OutcomePlot.TrialRate.YData = [0, cumsum(trialData.CinDuration(2:lastTrial-1) > 0)];
end
MainPlot(BpodSystem.GUIHandles.OutcomePlot, 'update', lastTrial);
drawnow;
end


function setData(data)
global BpodSystem
BpodSystem.Data = data;
end


function runStep(stepFunction)
% One failing step must not prevent the others
try
    stepFunction();
catch stepError
    fprintf('Warning: %s failed: %s\n', func2str(stepFunction), stepError.message);
end
end


function on = isSwitchedOn(parameterName)
global TaskParameters
on = isfield(TaskParameters.GUI, parameterName) && TaskParameters.GUI.(parameterName);
end


function condition = husbandryCondition(Info)
% Same rat_id and timestamp as WriteToHusbandryLog
ratId = str2double(Info.Subject);
if strcmp(Info.Subject, 'FakeSubject')
    ratId = -1;
elseif isnan(ratId)
    ratId = -2;
end
try
    sessionStart = datestr(strcat(Info.SessionDate, '-', Info.SessionStartTime_UTC));
catch
    sessionStart = 'unreadable'; % the query then fails and nothing is written
end
condition = sprintf('rat_id = %d AND "timestamp" = ''%s''', ratId, sessionStart);
end


function status = rowStatus(tableName, condition)
% 'present', 'missing', or 'unknown' if the database could not be asked
status = 'unknown';
try
    conn = ConnectToSQL();
    closeConnection = onCleanup(@() close(conn));
    rows = fetch(conn, sprintf('SELECT 1 AS found FROM %s WHERE %s LIMIT 1', tableName, condition));
    if size(rows, 1) > 0
        status = 'present';
    else
        status = 'missing';
    end
catch queryError
    fprintf('Warning: could not query %s: %s\n', tableName, queryError.message);
end
end


function ok = report(item, ok)
if ok
    fprintf('  OK       %s\n', item);
else
    fprintf('  MISSING  %s\n', item);
end
end


function cleanUp(originalFolder, protocolFolder, originalFigures)
global BpodSystem
try
    close(BpodSystem.ProtocolFigures.SideOutcomePlotFig);
catch
end
BpodSystem.ProtocolFigures = originalFigures;
cd(originalFolder);
rmpath(protocolFolder);
end
