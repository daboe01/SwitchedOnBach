/*
 * SBModules.j
 * Switched-On Bach II
 * Copyright (c) 2023-2026 Daniel Boehringer
 * SPDX-License-Identifier: MIT
 *
 * Module catalogue. Every module on the patchbay is a plain key-value
 * dictionary (so it works with EFLaceView's bindings); this file describes
 * what each kind of module looks like: its jacks, its knobs and its colour.
 */

@import <Foundation/Foundation.j>
@import <AppKit/CPColor.j>

// signal kinds carried by jacks and cables
SBSignalAudio = @"audio";
SBSignalCV    = @"cv";
SBSignalPitch = @"pitch";
SBSignalGate  = @"gate";

var SBSignalColors = nil,
    SBModuleCounter = 0;

// --------------------------------------------------------------------------------
// Parameter formatting
// --------------------------------------------------------------------------------

function SBFormatValue(aValue, aUnit)
{
    switch (aUnit)
    {
        case "Hz":
            return aValue >= 1000 ? (aValue / 1000).toFixed(aValue >= 10000 ? 1 : 2) + " kHz" : Math.round(aValue) + " Hz";
        case "rate":
            return aValue < 1 ? aValue.toFixed(2) + " Hz" : aValue.toFixed(1) + " Hz";
        case "s":
            return aValue < 1 ? Math.round(aValue * 1000) + " ms" : aValue.toFixed(2) + " s";
        case "ct":
            return (aValue > 0 ? "+" : "") + Math.round(aValue) + " ct";
        case "%":
            return Math.round(aValue * 100) + " %";
        case "oct":
            return (aValue > 0 ? "+" : "") + Math.round(aValue);
        default:
            return aValue.toFixed(1);
    }
}

// --------------------------------------------------------------------------------
// Catalogue
// --------------------------------------------------------------------------------

/*
    Each definition:
        title     shown in the module header
        group     catalogue section in the "Add Module" menu
        color     accent colour (hex)
        summary   one line for the inspector
        inputs    [label, signal kind]
        outputs   [label, signal kind]
        params    {key, label, type: "slider"|"popup", min, max, log, unit, options, value}
*/
var SBModuleDefinitions = {

    sequencer: {
        title: "Sequencer", group: "Sequencing", color: "5B5BD6",
        summary: "Plays one voice of the score as pitch and gate events.",
        inputs: [],
        outputs: [["Pitch", SBSignalPitch], ["Gate", SBSignalGate]],
        params: [
            {key: "part", label: "Voice", type: "popup", options: ["Arpeggio", "Tenor", "Pedal"], value: "Arpeggio"},
            {key: "octave", label: "Transpose", type: "slider", min: -2, max: 2, step: 1, unit: "oct", value: 0},
            {key: "gateLength", label: "Gate length", type: "slider", min: 0.1, max: 1, unit: "%", value: 0.85}
        ]
    },

    oscillator: {
        title: "Oscillator", group: "Sources", color: "E5731A",
        summary: "Voltage-controlled oscillator with glide and a detuned twin.",
        inputs: [["Pitch", SBSignalPitch], ["FM", SBSignalCV]],
        outputs: [["Out", SBSignalAudio]],
        params: [
            {key: "wave", label: "Waveform", type: "popup", options: ["Sawtooth", "Square", "Triangle", "Sine"], value: "Sawtooth"},
            {key: "octave", label: "Octave", type: "slider", min: -2, max: 2, step: 1, unit: "oct", value: 0},
            {key: "fine", label: "Fine tune", type: "slider", min: -50, max: 50, unit: "ct", value: 0},
            {key: "spread", label: "Twin detune", type: "slider", min: 0, max: 30, unit: "ct", value: 6},
            {key: "glide", label: "Glide", type: "slider", min: 0, max: 0.5, unit: "s", value: 0},
            {key: "fmDepth", label: "FM depth", type: "slider", min: 0, max: 1200, unit: "ct", value: 25}
        ]
    },

    noise: {
        title: "Noise", group: "Sources", color: "E5731A",
        summary: "White noise for breath, wind and percussion.",
        inputs: [],
        outputs: [["Out", SBSignalAudio]],
        params: [
            {key: "level", label: "Level", type: "slider", min: 0, max: 1, unit: "%", value: 0.3}
        ]
    },

    filter: {
        title: "Ladder Filter", group: "Shaping", color: "12A594",
        summary: "24 dB low-pass in the spirit of the Moog ladder.",
        inputs: [["In", SBSignalAudio], ["Cutoff", SBSignalCV]],
        outputs: [["Out", SBSignalAudio]],
        params: [
            {key: "cutoff", label: "Cutoff", type: "slider", min: 40, max: 12000, log: true, unit: "Hz", value: 900},
            {key: "resonance", label: "Resonance", type: "slider", min: 0, max: 20, unit: "", value: 4},
            {key: "modAmount", label: "Cutoff mod", type: "slider", min: 0, max: 8000, unit: "Hz", value: 2400}
        ]
    },

    envelope: {
        title: "Envelope", group: "Modulation", color: "8E4EC6",
        summary: "ADSR contour generator, triggered by a gate.",
        inputs: [["Gate", SBSignalGate]],
        outputs: [["Env", SBSignalCV]],
        params: [
            {key: "attack", label: "Attack", type: "slider", min: 0.001, max: 2, log: true, unit: "s", value: 0.005},
            {key: "decay", label: "Decay", type: "slider", min: 0.01, max: 3, log: true, unit: "s", value: 0.25},
            {key: "sustain", label: "Sustain", type: "slider", min: 0, max: 1, unit: "%", value: 0.4},
            {key: "release", label: "Release", type: "slider", min: 0.01, max: 4, log: true, unit: "s", value: 0.2}
        ]
    },

    lfo: {
        title: "LFO", group: "Modulation", color: "8E4EC6",
        summary: "Slow oscillator for vibrato and filter sweeps.",
        inputs: [],
        outputs: [["CV", SBSignalCV]],
        params: [
            {key: "wave", label: "Waveform", type: "popup", options: ["Sine", "Triangle", "Square", "Sawtooth"], value: "Sine"},
            {key: "rate", label: "Rate", type: "slider", min: 0.05, max: 20, log: true, unit: "rate", value: 5},
            {key: "depth", label: "Depth", type: "slider", min: 0, max: 1, unit: "%", value: 0.5}
        ]
    },

    amplifier: {
        title: "Amplifier", group: "Shaping", color: "2F9E5B",
        summary: "VCA. With CV patched in, the envelope opens it; otherwise it drones.",
        inputs: [["In", SBSignalAudio], ["CV", SBSignalCV]],
        outputs: [["Out", SBSignalAudio]],
        params: [
            {key: "level", label: "Level", type: "slider", min: 0, max: 1, unit: "%", value: 0.8}
        ]
    },

    mixer: {
        title: "Mixer", group: "Mixing", color: "2B7FD9",
        summary: "Four-channel mixer.",
        inputs: [["In 1", SBSignalAudio], ["In 2", SBSignalAudio], ["In 3", SBSignalAudio], ["In 4", SBSignalAudio]],
        outputs: [["Out", SBSignalAudio]],
        params: [
            {key: "level1", label: "Channel 1", type: "slider", min: 0, max: 1, unit: "%", value: 0.7},
            {key: "level2", label: "Channel 2", type: "slider", min: 0, max: 1, unit: "%", value: 0.7},
            {key: "level3", label: "Channel 3", type: "slider", min: 0, max: 1, unit: "%", value: 0.7},
            {key: "level4", label: "Channel 4", type: "slider", min: 0, max: 1, unit: "%", value: 0.7}
        ]
    },

    echo: {
        title: "Tape Echo", group: "Mixing", color: "2B7FD9",
        summary: "Feedback delay with a darkening repeat.",
        inputs: [["In", SBSignalAudio]],
        outputs: [["Out", SBSignalAudio]],
        params: [
            {key: "time", label: "Time", type: "slider", min: 0.05, max: 1.5, log: true, unit: "s", value: 0.34},
            {key: "feedback", label: "Feedback", type: "slider", min: 0, max: 0.9, unit: "%", value: 0.3},
            {key: "mix", label: "Mix", type: "slider", min: 0, max: 1, unit: "%", value: 0.18}
        ]
    },

    hall: {
        title: "Hall", group: "Mixing", color: "2B7FD9",
        summary: "Convolution reverb with a generated room.",
        inputs: [["In", SBSignalAudio]],
        outputs: [["Out", SBSignalAudio]],
        params: [
            {key: "size", label: "Decay", type: "slider", min: 0.4, max: 6, unit: "s", value: 2.6},
            {key: "mix", label: "Mix", type: "slider", min: 0, max: 1, unit: "%", value: 0.28}
        ]
    },

    output: {
        title: "Output", group: "Mixing", color: "3A3F47",
        summary: "Sends the signal to your speakers.",
        inputs: [["In", SBSignalAudio]],
        outputs: [],
        params: [
            {key: "volume", label: "Volume", type: "slider", min: 0, max: 1, unit: "%", value: 0.8}
        ]
    }
};

var SBModuleOrder = ["sequencer", "oscillator", "noise", "filter", "amplifier", "envelope", "lfo", "mixer", "echo", "hall", "output"];

// --------------------------------------------------------------------------------
// SBModuleDictionary
// --------------------------------------------------------------------------------

// A dictionary that only fires KVO when a value really changes, and that ignores
// EFLaceView's private bookkeeping keys when the patch is inspected.
@implementation SBModuleDictionary : CPDictionary

+ (CPArray)keysForNonBoundsProperties
{
    return [];
}

- (void)setValue:(id)aValue forKey:(CPString)aKey
{
    if ([self objectForKey:aKey] != aValue)
        [super setValue:aValue forKey:aKey];
}

@end

// EFView treats the jack lists as sets; plain arrays work if they answer -allObjects
@implementation CPArray (SBOutletsContainer)
- (CPArray)allObjects
{
    return self;
}
@end

// --------------------------------------------------------------------------------
// SBModules - factory and lookups
// --------------------------------------------------------------------------------

@implementation SBModules : CPObject

+ (CPArray)kinds
{
    return SBModuleOrder;
}

+ (JSObject)definitionForKind:(CPString)aKind
{
    return SBModuleDefinitions[aKind];
}

+ (JSObject)definitionForModule:(id)aModule
{
    return SBModuleDefinitions[[aModule valueForKey:@"kind"]];
}

+ (CPColor)colorForKind:(CPString)aKind
{
    return [CPColor colorWithHexString:SBModuleDefinitions[aKind].color];
}

+ (CPColor)colorForSignal:(CPString)aSignal
{
    if (!SBSignalColors)
        SBSignalColors = {
            "audio": [CPColor colorWithHexString:@"F2A516"],
            "cv":    [CPColor colorWithHexString:@"8E4EC6"],
            "pitch": [CPColor colorWithHexString:@"1F9E74"],
            "gate":  [CPColor colorWithHexString:@"E5484D"]
        };

    return SBSignalColors[aSignal] || [CPColor grayColor];
}

+ (CPString)nameForSignal:(CPString)aSignal
{
    return {"audio": "Audio", "cv": "Control voltage", "pitch": "Pitch", "gate": "Gate"}[aSignal];
}

// pitch only goes to pitch, gate only to gate; audio and CV are both voltages and mix freely
+ (BOOL)canConnectSignal:(CPString)aSource toSignal:(CPString)aDestination
{
    if (aSource === aDestination)
        return YES;

    var isVoltage = function(s) { return s === SBSignalAudio || s === SBSignalCV; };

    return isVoltage(aSource) && isVoltage(aDestination);
}

+ (id)moduleOfKind:(CPString)aKind atPoint:(CGPoint)aPoint
{
    return [self moduleOfKind:aKind atPoint:aPoint name:nil];
}

+ (id)moduleOfKind:(CPString)aKind atPoint:(CGPoint)aPoint name:(CPString)aName
{
    var def = SBModuleDefinitions[aKind],
        module = [SBModuleDictionary new];

    [module setValue:aKind forKey:@"kind"];
    [module setValue:@"m" + (++SBModuleCounter) forKey:@"uid"];
    [module setValue:def.title forKey:@"title"];
    [module setValue:aName || def.group forKey:@"subtitle"];
    [module setValue:[CPColor colorWithHexString:def.color] forKey:@"titleColor"];
    [module setValue:aPoint.x forKey:@"originX"];
    [module setValue:aPoint.y forKey:@"originY"];

    [module setValue:[self _holes:def.inputs] forKey:@"inputs"];
    [module setValue:[self _holes:def.outputs] forKey:@"outputs"];

    for (var i = 0; i < def.params.length; i++)
        [module setValue:def.params[i].value forKey:def.params[i].key];

    return module;
}

+ (CPArray)_holes:(JSObject)aList
{
    var holes = [];

    for (var i = 0; i < aList.length; i++)
    {
        var hole = [SBModuleDictionary new];
        [hole setValue:aList[i][0] forKey:@"label"];
        [hole setValue:aList[i][1] forKey:@"signal"];
        [hole setValue:i forKey:@"position"];
        holes.push(hole);
    }

    return holes;
}

+ (id)holeNamed:(CPString)aLabel inList:(CPArray)aList
{
    for (var i = 0; i < [aList count]; i++)
        if ([aList[i] valueForKey:@"label"] === aLabel)
            return aList[i];

    return nil;
}

// patch a cable from code, the same way EFLaceView does it interactively
+ (void)connect:(id)aSource output:(CPString)anOutput to:(id)aDestination input:(CPString)anInput
{
    var startHole = [self holeNamed:anOutput inList:[aSource valueForKey:@"outputs"]],
        endHole = [self holeNamed:anInput inList:[aDestination valueForKey:@"inputs"]];

    if (!startHole || !endHole)
        return;

    var laces = [startHole valueForKey:@"laces"] || [];
    laces = [laces arrayByAddingObject:endHole];

    [startHole setValue:aSource forKey:@"data"];
    [endHole setValue:aDestination forKey:@"data"];
    [startHole setValue:laces forKey:@"laces"];
}

@end
