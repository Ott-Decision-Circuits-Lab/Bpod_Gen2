function WriteSessionMetaToBpodSessionData
% This function runs when a session is stopped and requires user to note
% down session meta of behavioural data and, if any, specific modules.
% First draft in 2023-05-08 by Antonio Lee antonio@bccn-berlin.de

global BpodSystem
global TaskParameters

try
    if isempty(BpodSystem) || ~isfield(BpodSystem.Data, 'Custom') || BpodSystem.EmulatorMode || isempty(TaskParameters)
        disp('-> Not an experimental session. No post-session questionaire is needed.')
        return
    end
catch
    disp('Error: Logic check. No SessionMeta will be written.')
    return
end

%% protocol-specific review of the session (optional)
% A protocol folder can have a PostSessionReview.m that lets the user inspect the session. It writes
% BpodSystem.Data.Custom.SessionMeta.PokeReview and, with a decision, BehaviouralValidation and BehaviouralRemarks.
% Protocols without that file are not affected. Nothing here may stop the saving of the session.
HasReview = isfile('PostSessionReview.m');
try
    if HasReview
        PostSessionReview();
    end
catch ReviewError
    disp(['Warning: Session review failed: ' ReviewError.message])
end

%% guideline
try
    Guideline = ['You have closed a session and are invited to insert the ', ...
                 'corresponding session metadata, including the behaviour part. ',...
                 'You may leave any field empty.'];
    
    BoxTitle = 'Guideline';
    Option1= 'Proceed';
    Option2 = 'Skip';
    Default = 'Proceed';
    
    Answer = questdlg(Guideline, BoxTitle, Option1, Option2, Default);
    
    if string(Answer) ~= string(Option1)
        return
    end
catch
    disp('Error: Metadata Guideline dialogue. No SessionMeta will be written.')
    return
end

%% behavioural session
try
    BehaviouralQuestions = {'All\bf behavioural\rm hardwares functional (t/f): ',...
                            'Any particular remarks: ',...
                            'Cage number?',...
                            'Weight?',...
                            'For females, day after last oestrus?',...
                            'Reported by (full name)?'};
    
    BoxTitle = 'Behavioural';
    Dims = [1 50; 1 50; 1 20; 1 20; 1 50; 1 50];
    DefaultInput = {'t', '', '-1', '', '', 'Torben Ott'};
    opts.Interpreter = 'tex';
    
    % After a session review: the validation follows from the decision and is not asked again
    Ask = 1:numel(BehaviouralQuestions);
    if HasReview
        DefaultInput{1} = 'f'; % no decision or review failed: not valid unless confirmed
    end
    if isfield(BpodSystem.Data.Custom, 'SessionMeta') && isfield(BpodSystem.Data.Custom.SessionMeta, 'PokeReview')
        Meta = BpodSystem.Data.Custom.SessionMeta;
        if ~isempty(Meta.PokeReview.Decision)
            Ask = 2:numel(BehaviouralQuestions);
            DefaultInput{2} = Meta.BehaviouralRemarks;
        end
        if ~isempty(Meta.PokeReview.Reviewer)
            DefaultInput{6} = Meta.PokeReview.Reviewer;
        end
    end
    
    Answer = DefaultInput;
    NewAnswer = inputdlg(BehaviouralQuestions(Ask), BoxTitle, Dims(Ask, :), DefaultInput(Ask), opts);
    if ~isempty(NewAnswer)
        Answer(Ask) = NewAnswer;
    end
    
    if ismember(1, Ask)
        BpodSystem.Data.Custom.SessionMeta.BehaviouralValidation = false;
        if ismember(cell2mat(Answer(1)), ['t', 'T', 'true', 'True', '1'])
            BpodSystem.Data.Custom.SessionMeta.BehaviouralValidation = true;
        end
    end
    
    BpodSystem.Data.Custom.SessionMeta.BehaviouralRemarks = cell2mat(Answer(2));
    BpodSystem.Data.Custom.SessionMeta.CageNumber = cell2mat(Answer(3));
    BpodSystem.Data.Custom.SessionMeta.Weight = cell2mat(Answer(4));
    BpodSystem.Data.Custom.SessionMeta.EstrousPhase = cell2mat(Answer(5));
    BpodSystem.Data.Custom.SessionMeta.ReportBy = cell2mat(Answer(6));
    disp('-> Writing behavioural metadata is successful')
catch
    disp('Error: Behavioural Metadata. No behavioural SessionMeta will be written.')
end

%% photometry-related meta
try
    if isfield(TaskParameters.GUI, 'Photometry') && TaskParameters.GUI.Photometry
        PhotometryQuestions = {'All\bf photometry\rm setups functional (t/f)? ',...
                               'Any particular remarks: ',...
                               'Measured brain area: ',...
                               'Output power of LED1 (uW): ',...
                               'Sensor on green channel: ',...
                               'Amplification on the green channel: ',...
                               'Output power of LED2 (uW): ',...
                               'Sensor on red channel: ',...
                               'Amplification on the red channel: ',...
                               'Patch cable ID: '};
    
        BoxTitle = 'Photometry';
        Dims = [1 50; 1 50; 1 20; 1 20; 1 20; 1 20; 1 20; 1 20; 1 20; 1 20];
        DefaultInput = {'t', '', '', '20', '', '1', '20', 'tdTomato', '1', 'D20230717'};
        opts.Interpreter = 'tex';
        
        Answer = inputdlg(PhotometryQuestions, BoxTitle, Dims, DefaultInput, opts);
        
        if isempty(Answer)
            Answer = DefaultInput;
        end
        
        BpodSystem.Data.Custom.SessionMeta.PhotometryValidation = false;
        if ismember(cell2mat(Answer(1)), ['t', 'T', 'true', 'True', '1'])
            BpodSystem.Data.Custom.SessionMeta.PhotometryValidation = true;
        end
        
        BpodSystem.Data.Custom.SessionMeta.PhotometryRemarks = cell2mat(Answer(2));
        BpodSystem.Data.Custom.SessionMeta.PhotometryBrainArea = cell2mat(Answer(3));
        
        BpodSystem.Data.Custom.SessionMeta.LED1Power = cell2mat(Answer(4));
        BpodSystem.Data.Custom.SessionMeta.PhotometryGreenSensor = cell2mat(Answer(5));
        BpodSystem.Data.Custom.SessionMeta.PhotometryGreenAmplification = cell2mat(Answer(6));
        
        BpodSystem.Data.Custom.SessionMeta.LED2Power = cell2mat(Answer(7));
        BpodSystem.Data.Custom.SessionMeta.PhotometryRedSensor = cell2mat(Answer(8));
        BpodSystem.Data.Custom.SessionMeta.PhotometryRedAmplification = cell2mat(Answer(9));
        
        BpodSystem.Data.Custom.SessionMeta.PhotometryPatchCableID = cell2mat(Answer(10));
    
        disp('-> Writing photometry metadata is successful')
    end
catch
    disp('Error: Photometry Metadata. No Photometry SessionMeta will be written.')
end

%% Ephys-related meta
try
    if isfield(TaskParameters.GUI, 'EphysSession') && TaskParameters.GUI.EphysSession
        EphysQuestions = {'All\bf ephys\rm setups functional (t/f)? ',...
                          'Any particular remarks: ',...
                          'Measured brain area: ',...
                          'Probe(s) type: '};
        
        BoxTitle = 'Electrophysiology';
        Dims = [1 50; 1 50; 1 50; 1 50];
        DefaultInput = {'t', '', '', 'Neuropixels 1.0'};
        opts.Interpreter = 'tex';
    
        Answer = inputdlg(EphysQuestions, BoxTitle, Dims, DefaultInput, opts);
        
        if isempty(Answer)
            Answer = DefaultInput;
        end
        
        BpodSystem.Data.Custom.SessionMeta.EphysValidation = false;
        if ismember(cell2mat(Answer(1)), ['t', 'T', 'true', 'True', '1'])
            BpodSystem.Data.Custom.SessionMeta.EphysValidation = true;
        end
        
        BpodSystem.Data.Custom.SessionMeta.EphysRemarks = cell2mat(Answer(2));
        BpodSystem.Data.Custom.SessionMeta.EphysBrainArea = cell2mat(Answer(3));
        BpodSystem.Data.Custom.SessionMeta.EphysProbe = cell2mat(Answer(4));
    
        disp('-> Writing ephys metadata is successful')
    end
catch
    disp('Error: Ephys Metadata. No Ephys SessionMeta will be written.')
end

%% Pharm-related meta
if isfield(TaskParameters.GUI, 'PharmacologyOn') && TaskParameters.GUI.PharmacologyOn
    PharmQuestions = {'Weight of the animal: ',...
                      'Drug name: ',...
                      'Dosage (mg per kg rat): ',...
                      'Route of administration: '};

    BoxTitle = 'Pharmacology';
    Dims = [1 50; 1 50; 1 20; 1 50];
    DefaultInput = {'', 'psilocybin', '', 'i.p.'};
    opts.Interpreter = 'tex';

    Answer = inputdlg(PharmQuestions, BoxTitle, Dims, DefaultInput, opts);
    
    if isempty(Answer)
        Answer = DefaultInput;
    end
    
    BpodSystem.Data.Custom.SessionMeta.AnimalWeight = cell2mat(Answer(1));
    BpodSystem.Data.Custom.SessionMeta.AdministratedDrug = cell2mat(Answer(2));
    BpodSystem.Data.Custom.SessionMeta.AdministratedDosage = cell2mat(Answer(3));
    BpodSystem.Data.Custom.SessionMeta.AdministrationRoute = cell2mat(Answer(4));
    
    disp('-> Writing pharmacology metadata is successful')
end

%% Opto-related meta
try
    if isfield(TaskParameters.GUI, 'LaserTrials') && TaskParameters.GUI.LaserTrials
        OptoQuestions = {'All\bf opto\rm setups functional (t/f)? ',...
                         'Any particular remarks: ',...
                         'Light source connected by AOM Ch3:',...
                         'Wave length of Ch3 light (nm):',...
                         'Power of Ch3 light when continuously on (mW):',...
                         'Stimulated brain area(s) by Ch3: ',...
                         'Light source connected by AOM Ch4:',...
                         'Wave length of Ch4 light (nm):',...
                         'Power of Ch4 light when continuously on (mW):',...
                         'Stimulated brain area(s) by Ch4: '};
        
        BoxTitle = 'Optogenetics';
        Dims = [1 50; 1 50; 1 50; 1 50];
        DefaultInput = {'t', '', 'Laser', '465', '10', 'Diode laser', '635', '10', '', ''};
        opts.Interpreter = 'tex';
    
        Answer = inputdlg(OptoQuestions, BoxTitle, Dims, DefaultInput, opts);
        
        if isempty(Answer)
            Answer = DefaultInput;
        end
        
        BpodSystem.Data.Custom.SessionMeta.OptoValidation = false;
        if ismember(cell2mat(Answer(1)), ['t', 'T', 'true', 'True', '1'])
            BpodSystem.Data.Custom.SessionMeta.OptoValidation = true;
        end
        
        BpodSystem.Data.Custom.SessionMeta.OptoRemarks = cell2mat(Answer(2));
        BpodSystem.Data.Custom.SessionMeta.OptoCh3LightSource = cell2mat(Answer(3));
        BpodSystem.Data.Custom.SessionMeta.OptoCh3WaveLength = cell2mat(Answer(4));
        BpodSystem.Data.Custom.SessionMeta.OptoCh3Power = cell2mat(Answer(5));
        BpodSystem.Data.Custom.SessionMeta.OptoCh3BrainAreas = cell2mat(Answer(6));

        BpodSystem.Data.Custom.SessionMeta.OptoCh4LightSource = cell2mat(Answer(7));
        BpodSystem.Data.Custom.SessionMeta.OptoCh4WaveLength = cell2mat(Answer(8));
        BpodSystem.Data.Custom.SessionMeta.OptoCh4Power = cell2mat(Answer(9));
        BpodSystem.Data.Custom.SessionMeta.OptoCh4BrainAreas = cell2mat(Answer(10));
    
        disp('-> Writing optogenetic metadata is successful')
    end
catch
    disp('Error: Opto Metadata. No Opto SessionMeta will be written.')
end

end % end function