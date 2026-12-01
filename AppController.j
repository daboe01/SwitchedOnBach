/*
 * AppController.j
 * Switched-On Bach II
 *
 * A modular synthesizer on the EFLaceView patchbay, in the spirit of
 * Wendy Carlos' "Switched-On Bach" (1968): monophonic Moog-style voices,
 * patched by hand, playing Bach one line at a time. Any MIDI file can be
 * loaded too: its tracks are split into monophonic lines for the sequencers.
 *
 * Copyright (c) 2023-2026 Daniel Boehringer
 * SPDX-License-Identifier: MIT
 */

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>
@import "EFLaceView.j"
@import "EFView.j"
@import "SBModules.j"
@import "SBScore.j"
@import "SBMidiFile.j"
@import "SBSynthEngine.j"
@import "SBViews.j"

var SBTopBarHeight    = 60.0,
    SBStatusBarHeight = 28.0,
    SBInspectorWidth  = 300.0,
    SBMonitorHeight   = 176.0,
    SBPatchbaySize    = CGSizeMake(1500, 1000);

// --------------------------------------------------------------------------------
// SBWindow - the space bar starts and stops playback from anywhere
// --------------------------------------------------------------------------------

@implementation SBWindow : CPWindow

- (void)sendEvent:(CPEvent)anEvent
{
    if ([anEvent type] === CPKeyDown && [anEvent charactersIgnoringModifiers] === @" " &&
        ![[self firstResponder] isKindOfClass:[CPTextField class]])
    {
        [[CPApp delegate] togglePlay:self];
        return;
    }

    [super sendEvent:anEvent];
}

@end

// --------------------------------------------------------------------------------
// AppController
// --------------------------------------------------------------------------------

@implementation AppController : CPObject
{
    CPWindow            _window;
    EFLaceView          _laceView;
    CPScrollView        _patchScrollView;
    CPArrayController   _modules;

    SBSynthEngine       _engine;
    SBScore             _score;
    SBScore             _builtInScore;
    SBScore             _midiScore;
    JSObject            _fileInput;
    CPTimer             _displayTimer;

    SBInspector         _inspector;
    SBScopeView         _scope;

    CPButton            _playButton;
    CPTextField         _positionLabel;
    CPProgressIndicator _progress;
    CPTextField         _tempoLabel;
    CPSlider            _tempoSlider;
    CPButton            _removeButton;
    CPTextField         _statusLabel;
    CPTextField         _pieceLabel;
    CPPopUpButton       _musicButton;
    JSObject            _statusTimeout;
}

- (void)applicationDidFinishLaunching:(CPNotification)aNotification
{
    SBAccentColor = [CPColor colorWithHexString:@"1780FB"];

    _builtInScore = [SBScore preludeInCMajor];
    _score = _builtInScore;
    _engine = [SBSynthEngine new];
    [_engine setScore:_score];
    [_engine setTempo:[_score defaultTempo]];
    [_engine setDelegate:self];

    _modules = [CPArrayController new];
    [_modules setAvoidsEmptySelection:NO];

    _window = [[SBWindow alloc] initWithContentRect:CGRectMakeZero() styleMask:CPBorderlessBridgeWindowMask];

    var contentView = [_window contentView];

    [contentView setBackgroundColor:[CPColor colorWithHexString:@"F3F4F6"]];

    [self _buildTopBarIn:contentView];
    [self _buildPatchbayIn:contentView];
    [self _buildSidebarIn:contentView];
    [self _buildStatusBarIn:contentView];

    [self _loadDefaultPatch];

    [_modules addObserver:self forKeyPath:@"arrangedObjects" options:0 context:nil];
    [_modules addObserver:self forKeyPath:@"selectionIndexes" options:0 context:nil];
    [self _patchDidChange];
    [self _selectionDidChange];

    [self _assignParts];
    [self _installDropTarget];

    [_window orderFront:self];
    [_window makeFirstResponder:_laceView];

    if (![SBSynthEngine isSupported])
        [_statusLabel setStringValue:@"This browser has no Web Audio. Open the patchbay in a current Safari, Chrome or Firefox to hear it."];
}

// --------------------------------------------------------------------------------
// Interface
// --------------------------------------------------------------------------------

- (void)_buildTopBarIn:(CPView)contentView
{
    var width = CGRectGetWidth([contentView bounds]),
        bar = [[SBBarView alloc] initWithFrame:CGRectMake(0, 0, width, SBTopBarHeight)];

    [bar setLineAtBottom:YES];
    [bar setAutoresizingMask:CPViewWidthSizable];
    [contentView addSubview:bar];

    // identity
    var title = SBLabel(@"Switched-On Bach II", 15, nil, YES);
    [title setFrameOrigin:CGPointMake(20, 11)];
    [bar addSubview:title];

    _pieceLabel = SBLabel(@"", 12, [CPColor colorWithWhite:0.0 alpha:0.5], NO);
    [_pieceLabel setFrame:CGRectMake(20, 31, MAX(200, (width - 580) / 2 - 40), 18)];
    [_pieceLabel setLineBreakMode:CPLineBreakByTruncatingTail];
    [bar addSubview:_pieceLabel];
    [self _updatePieceLabel];

    // transport, centred
    var transport = [[CPView alloc] initWithFrame:CGRectMake((width - 580) / 2, 0, 580, SBTopBarHeight)];
    [transport setAutoresizingMask:CPViewMinXMargin | CPViewMaxXMargin];
    [bar addSubview:transport];

    var rewind = [[CPButton alloc] initWithFrame:CGRectMake(0, 17, 34, 26)];
    [rewind setImage:SBIcon(SBIconRewind)];
    [rewind setImagePosition:CPImageOnly];
    [rewind setTarget:self];
    [rewind setAction:@selector(rewind:)];
    [rewind setToolTip:@"Back to the first bar"];
    [transport addSubview:rewind];

    _playButton = [[CPButton alloc] initWithFrame:CGRectMake(40, 17, 84, 26)];
    [_playButton setImagePosition:CPImageLeft];
    [_playButton setTarget:self];
    [_playButton setAction:@selector(togglePlay:)];
    [_playButton setToolTip:@"Play or stop (space bar)"];
    [transport addSubview:_playButton];
    [self _updatePlayButton];

    _positionLabel = SBLabel(@"Bar 1 of " + [_score numberOfBars], 12, nil, YES);
    [_positionLabel setFrame:CGRectMake(142, 14, 160, 18)];
    [transport addSubview:_positionLabel];

    _progress = [[CPProgressIndicator alloc] initWithFrame:CGRectMake(142, 34, 150, 12)];
    [_progress setStyle:CPProgressIndicatorBarStyle];
    [_progress setIndeterminate:NO];
    [_progress setMinValue:0];
    [_progress setMaxValue:[_score numberOfSteps]];
    [_progress setDoubleValue:0];
    [_progress setControlSize:CPSmallControlSize];
    [transport addSubview:_progress];

    var tempoTitle = SBLabel(@"Tempo", 11, [CPColor colorWithWhite:0.0 alpha:0.5], NO);
    [tempoTitle setFrameOrigin:CGPointMake(322, 13)];
    [transport addSubview:tempoTitle];

    _tempoLabel = SBLabel(@"000 BPM", 11, nil, YES);
    [_tempoLabel setAlignment:CPRightTextAlignment];
    [_tempoLabel setFrame:CGRectMake(410, 13, 90, 16)];
    [transport addSubview:_tempoLabel];

    _tempoSlider = [[CPSlider alloc] initWithFrame:CGRectMake(320, 30, 182, 20)];
    [_tempoSlider setMinValue:30];
    [_tempoSlider setMaxValue:220];
    [_tempoSlider setDoubleValue:[_engine tempo]];
    [_tempoSlider setContinuous:YES];
    [_tempoSlider setTarget:self];
    [_tempoSlider setAction:@selector(changeTempo:)];
    [_tempoSlider setControlSize:CPSmallControlSize];
    [transport addSubview:_tempoSlider];
    [self changeTempo:_tempoSlider];

    var loop = [CPCheckBox checkBoxWithTitle:@"Loop"];
    [loop setState:CPOnState];
    [loop setFrameOrigin:CGPointMake(512, 20)];
    [loop setTarget:self];
    [loop setAction:@selector(toggleLoop:)];
    [transport addSubview:loop];

    // music and patch editing, right
    var right = [[CPView alloc] initWithFrame:CGRectMake(width - 410, 0, 410, SBTopBarHeight)];
    [right setAutoresizingMask:CPViewMinXMargin];
    [bar addSubview:right];

    _musicButton = [[CPPopUpButton alloc] initWithFrame:CGRectMake(0, 17, 130, 26) pullsDown:YES];
    [_musicButton setToolTip:@"Choose what to play, or open a MIDI file"];
    [right addSubview:_musicButton];
    [self _rebuildMusicMenu];

    var add = [[CPPopUpButton alloc] initWithFrame:CGRectMake(140, 17, 150, 26) pullsDown:YES];
    [add addItemWithTitle:@"Add Module"];
    [[add itemAtIndex:0] setImage:SBIcon(SBIconPlus)];

    var kinds = [SBModules kinds], lastGroup = nil;

    for (var i = 0; i < kinds.length; i++)
    {
        var def = [SBModules definitionForKind:kinds[i]];

        if (def.group !== lastGroup)
        {
            if (lastGroup)
                [[add menu] addItem:[CPMenuItem separatorItem]];

            var header = [[CPMenuItem alloc] initWithTitle:def.group action:nil keyEquivalent:@""];
            [header setEnabled:NO];
            [[add menu] addItem:header];
            lastGroup = def.group;
        }

        var item = [[CPMenuItem alloc] initWithTitle:def.title action:@selector(addModule:) keyEquivalent:@""];
        [item setTarget:self];
        [item setRepresentedObject:kinds[i]];
        [item setIndentationLevel:1];
        [[add menu] addItem:item];
    }

    [[add menu] addItem:[CPMenuItem separatorItem]];
    var restore = [[CPMenuItem alloc] initWithTitle:@"Restore Factory Patch" action:@selector(restorePatch:) keyEquivalent:@""];
    [restore setTarget:self];
    [[add menu] addItem:restore];

    [[add menu] setAutoenablesItems:NO];
    [add setToolTip:@"Put a new module on the patchbay"];
    [right addSubview:add];

    _removeButton = [[CPButton alloc] initWithFrame:CGRectMake(300, 17, 96, 26)];
    [_removeButton setTitle:@"Remove"];
    [_removeButton setImage:SBIcon(SBIconTrash)];
    [_removeButton setImagePosition:CPImageLeft];
    [_removeButton setTarget:self];
    [_removeButton setAction:@selector(removeSelectedModules:)];
    [_removeButton setToolTip:@"Remove the selected modules (Delete)"];
    [right addSubview:_removeButton];
}

- (void)_buildPatchbayIn:(CPView)contentView
{
    var bounds = [contentView bounds],
        frame = CGRectMake(0, SBTopBarHeight, CGRectGetWidth(bounds) - SBInspectorWidth, CGRectGetHeight(bounds) - SBTopBarHeight - SBStatusBarHeight);

    _patchScrollView = [[CPScrollView alloc] initWithFrame:frame];
    [_patchScrollView setAutoresizingMask:CPViewWidthSizable | CPViewHeightSizable];
    [_patchScrollView setAutohidesScrollers:YES];
    [_patchScrollView setBorderType:CPNoBorder];

    _laceView = [[EFLaceView alloc] initWithFrame:CGRectMake(0, 0, SBPatchbaySize.width, SBPatchbaySize.height)];
    [_laceView setDelegate:self];
    [_laceView bind:@"selectionIndexes" toObject:_modules withKeyPath:@"selectionIndexes" options:nil];
    [_laceView bind:@"dataObjects" toObject:_modules withKeyPath:@"arrangedObjects" options:nil];

    [_patchScrollView setDocumentView:_laceView];
    [contentView addSubview:_patchScrollView];
}

- (void)_buildSidebarIn:(CPView)contentView
{
    var bounds = [contentView bounds],
        height = CGRectGetHeight(bounds) - SBTopBarHeight - SBStatusBarHeight,
        sidebar = [[SBSidebarView alloc] initWithFrame:CGRectMake(CGRectGetWidth(bounds) - SBInspectorWidth, SBTopBarHeight, SBInspectorWidth, height)];

    [sidebar setAutoresizingMask:CPViewMinXMargin | CPViewHeightSizable];
    [contentView addSubview:sidebar];

    _inspector = [[SBInspector alloc] initWithFrame:CGRectMake(1, 0, SBInspectorWidth - 1, height - SBMonitorHeight)];
    [_inspector setAutoresizingMask:CPViewHeightSizable];
    [_inspector setDelegate:self];
    [sidebar addSubview:_inspector];

    // monitor, pinned to the bottom of the sidebar
    var monitor = [[CPView alloc] initWithFrame:CGRectMake(1, height - SBMonitorHeight, SBInspectorWidth - 1, SBMonitorHeight)];
    [monitor setAutoresizingMask:CPViewMinYMargin];
    [sidebar addSubview:monitor];

    var rule = [[CPView alloc] initWithFrame:CGRectMake(20, 0, SBInspectorWidth - 41, 1)];
    [rule setBackgroundColor:[CPColor colorWithWhite:0.0 alpha:0.08]];
    [monitor addSubview:rule];

    var title = SBLabel(@"Output", 11, [CPColor colorWithWhite:0.0 alpha:0.5], YES);
    [title setFrameOrigin:CGPointMake(20, 14)];
    [monitor addSubview:title];

    var volume = [[CPSlider alloc] initWithFrame:CGRectMake(150, 13, SBInspectorWidth - 171, 18)];
    [volume setMinValue:0];
    [volume setMaxValue:1];
    [volume setDoubleValue:0.8];
    [volume setContinuous:YES];
    [volume setControlSize:CPSmallControlSize];
    [volume setTarget:self];
    [volume setAction:@selector(changeVolume:)];
    [volume setToolTip:@"Master volume"];
    [monitor addSubview:volume];

    var volumeLabel = SBLabel(@"Volume", 11, [CPColor colorWithWhite:0.0 alpha:0.5], NO);
    [volumeLabel setFrameOrigin:CGPointMake(102, 14)];
    [monitor addSubview:volumeLabel];

    _scope = [[SBScopeView alloc] initWithFrame:CGRectMake(20, 40, SBInspectorWidth - 41, SBMonitorHeight - 58)];
    [monitor addSubview:_scope];
}

- (void)_buildStatusBarIn:(CPView)contentView
{
    var bounds = [contentView bounds],
        bar = [[SBBarView alloc] initWithFrame:CGRectMake(0, CGRectGetHeight(bounds) - SBStatusBarHeight, CGRectGetWidth(bounds), SBStatusBarHeight)];

    [bar setAutoresizingMask:CPViewWidthSizable | CPViewMinYMargin];
    [contentView addSubview:bar];

    _statusLabel = SBLabel(@"", 11, [CPColor colorWithWhite:0.0 alpha:0.55], NO);
    [_statusLabel setFrame:CGRectMake(20, 6, CGRectGetWidth(bounds) - 40, 16)];
    [_statusLabel setAutoresizingMask:CPViewWidthSizable];
    [bar addSubview:_statusLabel];
    [self _showDefaultStatus];
}

- (void)_showDefaultStatus
{
    [_statusLabel setStringValue:@"Space plays and stops.   Drag between jacks to patch.   Delete removes the selected modules.   Drop a MIDI file anywhere to play it."];
}

// --------------------------------------------------------------------------------
// The factory patch: three Moog-style voices, one per line of the prelude
// --------------------------------------------------------------------------------

// Sound of each voice in the factory patch, top row first
var SBVoiceSounds = [
    {name: "Arpeggio",
     osc: {wave: "Sawtooth", spread: 8},
     flt: {cutoff: 650, resonance: 6, modAmount: 3400},
     env: {attack: 0.003, decay: 0.16, sustain: 0.12, release: 0.14},
     seq: {gateLength: 0.8}},
    {name: "Tenor", vibrato: YES,
     osc: {wave: "Square", spread: 4, fmDepth: 18},
     flt: {cutoff: 520, resonance: 3, modAmount: 1900},
     env: {attack: 0.04, decay: 0.6, sustain: 0.55, release: 0.35},
     seq: {}},
    {name: "Pedal",
     osc: {wave: "Sawtooth", spread: 12},
     flt: {cutoff: 300, resonance: 7, modAmount: 1400},
     env: {attack: 0.012, decay: 0.9, sustain: 0.6, release: 0.45},
     seq: {}},
    // only added when a MIDI file has a fourth line
    {name: "Fourth voice",
     osc: {wave: "Triangle", spread: 6},
     flt: {cutoff: 1400, resonance: 2, modAmount: 2200},
     env: {attack: 0.01, decay: 0.4, sustain: 0.5, release: 0.3},
     seq: {}}
];

var SBVoiceRowHeight = 226.0,
    SBVoiceTop = 24.0;

function SBMakeModule(aList, kind, x, y, name, values)
{
    var m = [SBModules moduleOfKind:kind atPoint:CGPointMake(x, y) name:name];

    for (var key in values)
        [m setValue:values[key] forKey:key];

    aList.push(m);
    return m;
}

// one complete Moog-style voice: sequencer, oscillator, filter, amplifier and envelope
- (CPArray)_voiceWithSound:(JSObject)v atY:(float)y mixer:(id)aMixer input:(CPString)anInput
{
    var all = [],
        seq = SBMakeModule(all, @"sequencer", 20, y, v.name, v.seq),
        osc = SBMakeModule(all, @"oscillator", 210, y, v.name, v.osc),
        flt = SBMakeModule(all, @"filter", 400, y, v.name, v.flt),
        amp = SBMakeModule(all, @"amplifier", 590, y, v.name, {level: 0.9}),
        env = SBMakeModule(all, @"envelope", 210, y + 112, v.name, v.env);

    [seq setValue:v.name forKey:@"part"];

    [SBModules connect:seq output:@"Pitch" to:osc input:@"Pitch"];
    [SBModules connect:seq output:@"Gate" to:env input:@"Gate"];
    [SBModules connect:osc output:@"Out" to:flt input:@"In"];
    [SBModules connect:flt output:@"Out" to:amp input:@"In"];
    [SBModules connect:env output:@"Env" to:amp input:@"CV"];
    [SBModules connect:env output:@"Env" to:flt input:@"Cutoff"];

    if (aMixer)
        [SBModules connect:amp output:@"Out" to:aMixer input:anInput];

    // a gentle vibrato on the held tenor notes
    if (v.vibrato)
    {
        var lfo = SBMakeModule(all, @"lfo", 20, y + 112, @"Vibrato", {rate: 5.2, depth: 0.6});
        [SBModules connect:lfo output:@"CV" to:osc input:@"FM"];
    }

    return all;
}

- (void)_loadDefaultPatch
{
    var all = [];

    var mixer = SBMakeModule(all, @"mixer", 770, 236, @"Main mix", {level1: 0.55, level2: 0.42, level3: 0.62, level4: 0.5}),
        echo = SBMakeModule(all, @"echo", 950, 60, @"Long repeats", {time: 0.68, feedback: 0.22, mix: 0.14}),
        hall = SBMakeModule(all, @"hall", 950, 250, @"Large hall", {size: 2.8, mix: 0.3}),
        output = SBMakeModule(all, @"output", 950, 440, @"Speakers", {volume: 0.85});

    for (var i = 0; i < 3; i++)
        all = all.concat([self _voiceWithSound:SBVoiceSounds[i] atY:SBVoiceTop + i * SBVoiceRowHeight mixer:mixer input:@"In " + (i + 1)]);

    [SBModules connect:mixer output:@"Out" to:echo input:@"In"];
    [SBModules connect:echo output:@"Out" to:hall input:@"In"];
    [SBModules connect:hall output:@"Out" to:output input:@"In"];

    [_modules setSelectionIndexes:[CPIndexSet indexSet]];
    [_modules addObjects:all];
    [_modules setSelectionIndexes:[CPIndexSet indexSet]];
}

// --------------------------------------------------------------------------------
// Music: the built-in prelude or a MIDI file
// --------------------------------------------------------------------------------

- (void)_rebuildMusicMenu
{
    [_musicButton removeAllItems];
    [_musicButton addItemWithTitle:@"Music"];
    [[_musicButton itemAtIndex:0] setImage:SBIcon(SBIconMusic)];

    var menu = [_musicButton menu],
        scores = _midiScore ? [_builtInScore, _midiScore] : [_builtInScore];

    for (var i = 0; i < scores.length; i++)
    {
        var item = [[CPMenuItem alloc] initWithTitle:[scores[i] title] action:@selector(chooseMusic:) keyEquivalent:@""];
        [item setTarget:self];
        [item setRepresentedObject:scores[i]];
        [item setState:scores[i] === _score ? CPOnState : CPOffState];
        [menu addItem:item];
    }

    [menu addItem:[CPMenuItem separatorItem]];

    var open = [[CPMenuItem alloc] initWithTitle:@"Open MIDI File…" action:@selector(openMIDIFile:) keyEquivalent:@""];
    [open setTarget:self];
    [menu addItem:open];
}

- (void)_updatePieceLabel
{
    [_pieceLabel setStringValue:[_score title] + @" " + [_score subtitle]];
}

- (void)chooseMusic:(id)sender
{
    if ([sender representedObject] === _score)
        return;

    [self _loadScore:[sender representedObject]];
    clearTimeout(_statusTimeout);
    [self _showDefaultStatus];
}

// The file dialog has to open inside the click, so the input element is clicked directly
- (void)openMIDIFile:(id)sender
{
    if (!_fileInput)
    {
        var controller = self;

        _fileInput = document.createElement("input");
        _fileInput.type = "file";
        _fileInput.accept = ".mid,.midi,.kar,audio/midi,audio/x-midi";
        _fileInput.style.display = "none";
        _fileInput.addEventListener("change", function()
        {
            if (_fileInput.files.length)
                [controller _readMIDIFile:_fileInput.files[0]];

            _fileInput.value = "";
        });
        document.body.appendChild(_fileInput);
    }

    _fileInput.click();
}

- (void)_installDropTarget
{
    var controller = self,
        hasFiles = function(e) { return e.dataTransfer && Array.prototype.indexOf.call(e.dataTransfer.types, "Files") >= 0; },
        flush = function() { [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode]; };

    // capture phase, so Cappuccino's own drag handling never sees desktop files
    window.addEventListener("dragover", function(e)
    {
        if (!hasFiles(e))
            return;

        e.preventDefault();
        e.stopPropagation();
        e.dataTransfer.dropEffect = "copy";
        [controller _setStatus:@"Drop the MIDI file to play it." for:2];
        flush();
    }, true);

    window.addEventListener("drop", function(e)
    {
        if (!hasFiles(e))
            return;

        e.preventDefault();
        e.stopPropagation();

        if (e.dataTransfer.files.length)
            [controller _readMIDIFile:e.dataTransfer.files[0]];

        flush();
    }, true);
}

- (void)_readMIDIFile:(JSObject)aFile
{
    var controller = self,
        reader = new FileReader();

    reader.onload = function()
    {
        try
        {
            var score = [SBScore scoreWithMIDIData:reader.result fileName:aFile.name];
            [controller _didLoadMIDIScore:score];
        }
        catch (e)
        {
            [controller _showOpenError:(e && e.isMIDIError ? e.message : "The file could not be read as MIDI (" + e + ").") fileName:aFile.name];
        }

        [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
    };

    reader.onerror = function()
    {
        [controller _showOpenError:@"The browser could not read the file." fileName:aFile.name];
        [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
    };

    reader.readAsArrayBuffer(aFile);
}

- (void)_showOpenError:(CPString)aMessage fileName:(CPString)aName
{
    var alert = [CPAlert new];
    [alert setAlertStyle:CPWarningAlertStyle];
    [alert setMessageText:@"“" + aName + @"” can’t be played"];
    [alert setInformativeText:aMessage];
    [alert addButtonWithTitle:@"OK"];
    [alert beginSheetModalForWindow:_window modalDelegate:nil didEndSelector:nil contextInfo:nil];
}

- (void)_didLoadMIDIScore:(SBScore)aScore
{
    _midiScore = aScore;
    [self _loadScore:aScore];

    var parts = [aScore partNames],
        voices = [[self _sequencers] count],
        message = @"Loaded “" + [aScore title] + @"”: " + parts.length + (parts.length === 1 ? @" line, " : @" lines, ") +
                  [aScore numberOfBars] + @" bars at " + [aScore defaultTempo] + @" BPM.";

    if (parts.length > voices)
        message += @" " + (parts.length - voices) + @" more " + (parts.length - voices === 1 ? @"line has" : @"lines have") +
                   @" no voice yet: add a Sequencer and pick it under Voice.";

    if ([aScore remark])
        message += @" " + [aScore remark];

    [self _setStatus:message for:12];
}

- (void)_loadScore:(SBScore)aScore
{
    var wasPlaying = [_engine isPlaying];

    if (wasPlaying)
    {
        [_engine stop];
        [self _stopDisplay];
    }

    _score = aScore;
    [_engine setScore:aScore];

    [_progress setMaxValue:[aScore numberOfSteps]];
    [_tempoSlider setDoubleValue:[aScore defaultTempo]];
    [self changeTempo:_tempoSlider];

    [self _assignParts];
    [self _updatePieceLabel];
    [self _rebuildMusicMenu];
    [self _updatePosition];
    [self _updatePlayButton];
    [self _selectionDidChange];

    if (wasPlaying)
        [self togglePlay:self];
}

- (CPArray)_sequencers
{
    var all = [[_modules arrangedObjects] copy].filter(function(m) { return [m valueForKey:@"kind"] === @"sequencer"; });

    // top to bottom, as the voices are laid out
    return all.sort(function(a, b) { return [a valueForKey:@"originY"] - [b valueForKey:@"originY"] || [a valueForKey:@"originX"] - [b valueForKey:@"originX"]; });
}

- (BOOL)_isInputConnected:(id)aHole
{
    var modules = [_modules arrangedObjects];

    for (var i = 0; i < [modules count]; i++)
    {
        var outputs = [modules[i] valueForKey:@"outputs"] || [];

        for (var j = 0; j < [outputs count]; j++)
            if ([[outputs[j] valueForKey:@"laces"] || [] containsObject:aHole])
                return YES;
    }

    return NO;
}

// Gives every sequencer a line of the score, highest line to the top voice.
// If the score has more lines than voices, one more voice is patched into a free mixer input.
- (void)_assignParts
{
    var parts = [_score partNamesByPitch],
        sequencers = [self _sequencers];

    if (parts.length > sequencers.length && sequencers.length === 3)
    {
        var mixer = [[_modules arrangedObjects] copy].filter(function(m) { return [m valueForKey:@"kind"] === @"mixer"; })[0],
            input = mixer ? [SBModules holeNamed:@"In 4" inList:[mixer valueForKey:@"inputs"]] : nil;

        if (input && ![self _isInputConnected:input])
        {
            [_modules addObjects:[self _voiceWithSound:SBVoiceSounds[3] atY:SBVoiceTop + 3 * SBVoiceRowHeight mixer:mixer input:@"In 4"]];
            [_modules setSelectionIndexes:[CPIndexSet indexSet]];
            sequencers = [self _sequencers];
        }
    }

    for (var i = 0; i < sequencers.length; i++)
        [self _setPart:(i < parts.length ? parts[i] : SBScoreNoPart) ofSequencer:sequencers[i]];

    [_engine rebuild];
}

// The sequencer, and the modules of its voice that carry its name, are renamed after the line it plays
- (void)_setPart:(CPString)aPart ofSequencer:(id)aSequencer
{
    var oldName = [aSequencer valueForKey:@"subtitle"],
        newName = aPart === SBScoreNoPart ? @"Silent" : aPart,
        seen = [],
        queue = [aSequencer];

    [aSequencer setValue:aPart forKey:@"part"];

    while (queue.length)
    {
        var m = queue.shift();

        if ([seen containsObject:m])
            continue;

        seen.push(m);

        if ([m valueForKey:@"subtitle"] !== oldName)
            continue;

        [m setValue:newName forKey:@"subtitle"];

        var outputs = [m valueForKey:@"outputs"] || [];

        for (var j = 0; j < [outputs count]; j++)
        {
            var laces = [outputs[j] valueForKey:@"laces"] || [];

            for (var k = 0; k < [laces count]; k++)
                if ([laces[k] valueForKey:@"data"])
                    queue.push([laces[k] valueForKey:@"data"]);
        }
    }
}

- (void)_setStatus:(CPString)aMessage for:(float)seconds
{
    [_statusLabel setStringValue:aMessage];

    var controller = self;
    clearTimeout(_statusTimeout);
    _statusTimeout = setTimeout(function() { [controller _showDefaultStatus]; [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode]; }, seconds * 1000);
}

// --------------------------------------------------------------------------------
// Observing the patch
// --------------------------------------------------------------------------------

- (void)observeValueForKeyPath:(CPString)keyPath ofObject:(id)object change:(CPDictionary)change context:(id)context
{
    if (keyPath === @"arrangedObjects")
        [self _patchDidChange];
    else if (keyPath === @"selectionIndexes")
        [self _selectionDidChange];
}

- (void)_patchDidChange
{
    [self _pruneDanglingCables];
    [_engine setModules:[_modules arrangedObjects]];
    [_laceView setNeedsDisplay:YES];
}

// cables whose far end was on a module that has been removed
- (void)_pruneDanglingCables
{
    var modules = [_modules arrangedObjects];

    for (var i = 0; i < [modules count]; i++)
    {
        var outputs = [modules[i] valueForKey:@"outputs"] || [];

        for (var j = 0; j < [outputs count]; j++)
        {
            var laces = [outputs[j] valueForKey:@"laces"];

            if (![laces count])
                continue;

            var kept = laces.filter(function(hole) { return [modules containsObject:[hole valueForKey:@"data"]]; });

            if ([kept count] !== [laces count])
                [outputs[j] setValue:kept forKey:@"laces"];
        }
    }
}

- (void)_selectionDidChange
{
    var selected = [_modules selectedObjects];

    if ([selected count] === 1)
        [_inspector showModule:selected[0]];
    else
        [_inspector showOverviewWithCount:[selected count]];

    [_removeButton setEnabled:[selected count] > 0];
}

// --------------------------------------------------------------------------------
// EFLaceView delegate
// --------------------------------------------------------------------------------

- (CPColor)laceView:(EFLaceView)aView colorForSignal:(CPString)aSignal
{
    return [SBModules colorForSignal:aSignal];
}

- (BOOL)laceView:(EFLaceView)aView shouldConnectHole:(id)startHole toHole:(id)endHole
{
    return [SBModules canConnectSignal:[startHole valueForKey:@"signal"] toSignal:[endHole valueForKey:@"signal"]];
}

- (void)laceView:(EFLaceView)aView didConnectHole:(id)startHole toHole:(id)endHole
{
    [_engine rebuild];
    [[aView viewForData:[endHole valueForKey:@"data"]] setNeedsDisplay:YES];
    [[aView viewForData:[startHole valueForKey:@"data"]] setNeedsDisplay:YES];
}

- (void)laceView:(EFLaceView)aView didUnconnectHole:(id)startHole fromHole:(id)endHole
{
    [_engine rebuild];
    [[aView viewForData:[endHole valueForKey:@"data"]] setNeedsDisplay:YES];
    [[aView viewForData:[startHole valueForKey:@"data"]] setNeedsDisplay:YES];
}

- (void)laceView:(EFLaceView)aView showTooltipForHole:(id)aHole
{
    var module = [aHole valueForKey:@"data"],
        signal = [aHole valueForKey:@"signal"],
        isInput = [[module valueForKey:@"inputs"] containsObject:aHole];

    [self _setStatus:[module valueForKey:@"title"] + @" (" + [module valueForKey:@"subtitle"] + @"), " +
        (isInput ? @"input " : @"output ") + [aHole valueForKey:@"label"] + @": " + [SBModules nameForSignal:signal].toLowerCase() + @" signal" for:2.5];
}

// --------------------------------------------------------------------------------
// Inspector delegate
// --------------------------------------------------------------------------------

- (void)inspector:(SBInspector)anInspector setValue:(id)aValue forKey:(CPString)aKey ofModule:(id)aModule
{
    [aModule setValue:aValue forKey:aKey];
    [_engine module:aModule didChangeValue:aValue forKey:aKey];

    // a sequencer, and its voice, are named after the line it plays
    if ([aModule valueForKey:@"kind"] === @"sequencer" && aKey === @"part")
    {
        [self _setPart:aValue ofSequencer:aModule];
        [anInspector showModule:aModule];
    }
}

- (CPArray)inspector:(SBInspector)anInspector optionsForParam:(JSObject)aParam ofModule:(id)aModule
{
    if ([aModule valueForKey:@"kind"] === @"sequencer" && aParam.key === @"part")
        return [SBScoreNoPart].concat([_score partNames]);

    return aParam.options;
}

// --------------------------------------------------------------------------------
// Actions
// --------------------------------------------------------------------------------

- (void)togglePlay:(id)sender
{
    if ([_engine isPlaying])
    {
        [_engine stop];
        [self _stopDisplay];
    }
    else if ([_engine play])
    {
        [_scope setAnalyser:[_engine analyser]];
        [self _startDisplay];
    }

    [self _updatePlayButton];
}

- (void)rewind:(id)sender
{
    [_engine rewind];
    [self _updatePosition];
}

- (void)engineDidFinishPlaying:(SBSynthEngine)anEngine
{
    [self _stopDisplay];
    [anEngine rewind];
    [self _updatePosition];
    [self _updatePlayButton];
    [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
}

- (void)_updatePlayButton
{
    var playing = [_engine isPlaying];

    [_playButton setTitle:playing ? @"Stop" : @"Play"];
    [_playButton setImage:SBIcon(playing ? SBIconStop : SBIconPlay, playing ? "#1F1F1F" : "#1780FB")];
}

- (void)changeTempo:(id)sender
{
    var bpm = Math.round([sender doubleValue]);
    [_engine setTempo:bpm];
    [_tempoLabel setStringValue:bpm + @" BPM"];
}

- (void)toggleLoop:(id)sender
{
    [_engine setLoops:[sender state] === CPOnState];
}

- (void)changeVolume:(id)sender
{
    [_engine setMasterVolume:[sender doubleValue]];
}

- (void)addModule:(id)sender
{
    var kind = [sender representedObject],
        visible = [_patchScrollView documentVisibleRect],
        offset = ([[_modules arrangedObjects] count] % 5) * 18,
        point = CGPointMake(Math.round(CGRectGetMidX(visible) - 80 + offset), Math.round(CGRectGetMidY(visible) - 60 + offset)),
        module = [SBModules moduleOfKind:kind atPoint:point];

    // a new sequencer takes the first line nobody plays yet
    if (kind === @"sequencer")
    {
        var taken = [self _sequencers].map(function(m) { return [m valueForKey:@"part"]; }),
            free = [_score partNamesByPitch].filter(function(name) { return taken.indexOf(name) < 0; })[0];

        [module setValue:free || SBScoreNoPart forKey:@"part"];
        [module setValue:free || @"Silent" forKey:@"subtitle"];
    }

    [_modules addObject:module];
    [_modules setSelectedObjects:[module]];
    [_window makeFirstResponder:_laceView];
}

- (void)removeSelectedModules:(id)sender
{
    [_laceView delete:self];
}

- (void)restorePatch:(id)sender
{
    [_modules setSelectionIndexes:[CPIndexSet indexSet]];
    [_modules removeObjects:[[_modules arrangedObjects] copy]];
    [self _loadDefaultPatch];
    [self _assignParts];
    [_laceView setNeedsDisplay:YES];
}

// --------------------------------------------------------------------------------
// Live display: position, activity lights and oscilloscope at 30 fps
// --------------------------------------------------------------------------------

- (void)_startDisplay
{
    if (!_displayTimer)
        _displayTimer = [CPTimer scheduledTimerWithTimeInterval:1.0 / 30 target:self selector:@selector(_tick:) userInfo:nil repeats:YES];
}

- (void)_stopDisplay
{
    [_displayTimer invalidate];
    _displayTimer = nil;
    [self _tick:nil];
}

- (void)_tick:(CPTimer)aTimer
{
    [self _updatePosition];

    var modules = [_modules arrangedObjects];

    for (var i = 0; i < [modules count]; i++)
        [[_laceView viewForData:modules[i]] setActivity:[_engine activityForModule:modules[i]]];

    [_scope setNeedsDisplay:YES];
}

- (void)_updatePosition
{
    var step = [_engine currentStep];

    [_positionLabel setStringValue:@"Bar " + [_score barForStep:step] + @" of " + [_score numberOfBars]];
    [_progress setDoubleValue:step];
}

@end
