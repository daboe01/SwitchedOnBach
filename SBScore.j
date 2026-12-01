/*
 * SBScore.j
 * Switched-On Bach II
 * Copyright (c) 2023-2026 Daniel Boehringer
 * SPDX-License-Identifier: MIT
 *
 * Johann Sebastian Bach, Prelude in C major, BWV 846
 * (Das Wohltemperierte Klavier I, 1722 - public domain)
 *
 * Bach wrote one 5-note chord per bar, broken into the same figure twice:
 *
 *     n1 (held) . n2 (held) . n3 n4 n5 n3 n4 n5
 *
 * Wendy Carlos recorded Switched-On Bach one monophonic Moog line at a time.
 * We do the same: the figure is split into three monophonic voices
 * ("Pedal" = n1, "Tenor" = n2, "Arpeggio" = n3..n5) that can be patched
 * to separate oscillators.
 */

@import <Foundation/Foundation.j>

var SBNoteNumbers = {"C":0, "D":2, "E":4, "F":5, "G":7, "A":9, "B":11};

// "F#3" -> 54, "Bb2" -> 46 (MIDI note numbers, C4 = 60)
function SBMidi(aName)
{
    var m = /^([A-G])(#|b)?(-?\d)$/.exec(aName),
        n = SBNoteNumbers[m[1]];

    if (m[2] === "#")
        n++;
    else if (m[2] === "b")
        n--;

    return n + 12 * (parseInt(m[3], 10) + 1);
}

function SBMidiToFrequency(aMidi)
{
    return 440.0 * Math.pow(2, (aMidi - 69) / 12);
}

// One chord per bar, bars 1-32
var SBPreludeChords = [
    "C4 E4 G4 C5 E5",   "C4 D4 A4 D5 F5",   "B3 D4 G4 D5 F5",   "C4 E4 G4 C5 E5",
    "C4 E4 A4 E5 A5",   "C4 D4 F#4 A4 D5",  "B3 D4 G4 D5 G5",   "B3 C4 E4 G4 C5",
    "A3 C4 E4 G4 C5",   "D3 A3 D4 F#4 C5",  "G3 B3 D4 G4 B4",   "G3 Bb3 E4 G4 C#5",
    "F3 A3 D4 A4 D5",   "F3 Ab3 D4 F4 B4",  "E3 G3 C4 G4 C5",   "E3 F3 A3 C4 F4",
    "D3 F3 A3 C4 F4",   "G2 D3 G3 B3 F4",   "C3 E3 G3 C4 E4",   "C3 G3 Bb3 C4 E4",
    "F2 F3 A3 C4 E4",   "F#2 C3 A3 C4 Eb4", "Ab2 F3 B3 C4 D4",  "G2 F3 G3 B3 D4",
    "G2 E3 G3 C4 E4",   "G2 D3 G3 C4 F4",   "G2 D3 G3 B3 F4",   "G2 Eb3 A3 C4 F#4",
    "G2 E3 G3 C4 G4",   "G2 D3 G3 C4 F4",   "G2 D3 G3 B3 F4",   "C2 C3 G3 Bb3 E4"
];

// Bars 33 and 34 leave the pattern: a held low C plus a running line
var SBPreludeCoda = [
    "C3 F3 A3 C4 F4 C4 A3 C4 A3 F3 A3 F3 D3 F3 D3",
    "B2 G4 B4 D5 F5 D5 B4 D5 B4 G4 B4 D4 F4 E4 D4"
];

// --------------------------------------------------------------------------------
// SBScore
// --------------------------------------------------------------------------------
//
// A score is a set of named monophonic parts on a grid of steps. Each part maps
// a step to {note: MIDI number, length: steps}. A Sequencer module plays one part.

SBScoreNoPart = @"None";

@implementation SBScore : CPObject
{
    CPString    _title          @accessors(property=title);
    CPString    _subtitle       @accessors(property=subtitle);
    CPString    _remark         @accessors(property=remark);
    int         _numberOfBars   @accessors(readonly, property=numberOfBars);
    int         _numberOfSteps  @accessors(readonly, property=numberOfSteps);
    int         _defaultTempo   @accessors(readonly, property=defaultTempo);
    int         _stepsPerBeat   @accessors(readonly, property=stepsPerBeat);
    int         _stepsPerBar    @accessors(readonly, property=stepsPerBar);
    JSObject    _parts;         // part name -> { step: {note, length} }
    CPArray     _partNames;     // in the order they were added
    JSObject    _lastStep;      // part name -> last step that sounds
}

+ (SBScore)preludeInCMajor
{
    return [[self alloc] _initPrelude];
}

- (id)initWithTitle:(CPString)aTitle tempo:(int)aTempo stepsPerBeat:(int)stepsPerBeat stepsPerBar:(int)stepsPerBar
{
    if (self = [super init])
    {
        _title = aTitle;
        _subtitle = @"";
        _defaultTempo = aTempo;
        _stepsPerBeat = stepsPerBeat;
        _stepsPerBar = stepsPerBar;
        _parts = {};
        _partNames = [];
        _lastStep = {};
    }

    return self;
}

- (void)addPartNamed:(CPString)aName
{
    if (_parts[aName])
        return;

    _parts[aName] = {};
    _lastStep[aName] = 0;
    _partNames.push(aName);
}

- (void)addNote:(int)aMidi length:(int)aLength atStep:(int)aStep toPart:(CPString)aPart
{
    [self addPartNamed:aPart];
    _parts[aPart][aStep] = {note: aMidi, length: aLength};
    _lastStep[aPart] = Math.max(_lastStep[aPart], aStep + aLength);
}

// call once all notes are in: rounds the length up to whole bars, plus a breath
- (void)finish
{
    var end = 0;

    for (var name in _lastStep)
        end = Math.max(end, _lastStep[name]);

    _numberOfBars = Math.max(1, Math.ceil(end / _stepsPerBar));
    _numberOfSteps = end + _stepsPerBeat * 2;
}

- (CPArray)partNames
{
    return _partNames;
}

// highest part first: that is how the patch's voices are laid out, top to bottom
- (CPArray)partNamesByPitch
{
    var parts = _parts,
        average = function(name)
        {
            var sum = 0, n = 0;
            for (var step in parts[name]) { sum += parts[name][step].note; n++; }
            return n ? sum / n : 0;
        };

    return _partNames.slice().sort(function(a, b) { return average(b) - average(a); });
}

- (int)numberOfNotesInPart:(CPString)aPart
{
    return _parts[aPart] ? Object.keys(_parts[aPart]).length : 0;
}

// returns {note, length} or undefined
- (JSObject)noteAtStep:(int)aStep inPart:(CPString)aPart
{
    var part = _parts[aPart];
    return part ? part[aStep] : undefined;
}

- (int)barForStep:(int)aStep
{
    return Math.min(_numberOfBars, Math.floor(aStep / _stepsPerBar) + 1);
}

// --------------------------------------------------------------------------------
// The built-in prelude: sixteenth notes, so four steps per beat
// --------------------------------------------------------------------------------

- (id)_initPrelude
{
    if (self = [self initWithTitle:@"Prelude in C major, BWV 846" tempo:66 stepsPerBeat:4 stepsPerBar:16])
    {
        _subtitle = @"by J. S. Bach";

        [self addPartNamed:@"Arpeggio"];
        [self addPartNamed:@"Tenor"];
        [self addPartNamed:@"Pedal"];

        var bar = 0;

        for (; bar < SBPreludeChords.length; bar++)
        {
            var chord = SBPreludeChords[bar].split(" ").map(SBMidi);

            for (var half = 0; half < 2; half++)
            {
                var base = bar * 16 + half * 8;

                [self addNote:chord[0] length:8 atStep:base toPart:@"Pedal"];
                [self addNote:chord[1] length:7 atStep:base + 1 toPart:@"Tenor"];

                for (var i = 0; i < 6; i++)
                    [self addNote:chord[2 + (i % 3)] length:1 atStep:base + 2 + i toPart:@"Arpeggio"];
            }
        }

        for (var c = 0; c < SBPreludeCoda.length; c++, bar++)
        {
            var line = SBPreludeCoda[c].split(" ").map(SBMidi),
                base = bar * 16;

            [self addNote:SBMidi("C2") length:16 atStep:base toPart:@"Pedal"];

            for (var i = 0; i < line.length; i++)
                [self addNote:line[i] length:1 atStep:base + 1 + i toPart:@"Arpeggio"];
        }

        // final chord, held for a whole bar
        var base = bar * 16;
        [self addNote:SBMidi("C2") length:16 atStep:base toPart:@"Pedal"];
        [self addNote:SBMidi("E4") length:16 atStep:base toPart:@"Tenor"];
        [self addNote:SBMidi("C5") length:16 atStep:base toPart:@"Arpeggio"];

        [self finish];
    }

    return self;
}

@end
