/*
 * SBMidiFile.j
 * Switched-On Bach II
 * Copyright (c) 2023-2026 Daniel Boehringer
 * SPDX-License-Identifier: MIT
 *
 * Reads a Standard MIDI File (format 0 or 1) into an SBScore.
 *
 * The synth's voices are monophonic, like the Moog Wendy Carlos used, so
 * every track is split into as many single-note lines as its chords need:
 * a track "Organ" with three-note chords becomes "Organ", "Organ 2" and
 * "Organ 3", highest note first. Each line can then be patched to its own
 * sequencer, the way Carlos overdubbed one line at a time.
 */

@import <Foundation/Foundation.j>
@import "SBScore.j"

// 24 steps per quarter note fits 32nd notes and sixteenth-note triplets exactly
var SBMIDIStepsPerBeat = 24,
    SBMIDIDrumChannel = 9,
    SBMIDIMaximumParts = 16;

SBMIDIErrorDomain = @"SBMIDIErrorDomain";

function SBMIDIError(aMessage)
{
    var error = new Error(aMessage);
    error.isMIDIError = true;
    return error;
}

// --------------------------------------------------------------------------------
// Parsing: bytes -> tracks of {channel, note, start, end} in ticks
// --------------------------------------------------------------------------------

function SBParseMIDI(anArrayBuffer)
{
    var data = new DataView(anArrayBuffer),
        length = data.byteLength,
        p = 0;

    function need(n)
    {
        if (p + n > length)
            throw SBMIDIError("The file ends in the middle of a MIDI event. It may be damaged.");
    }
    function u8() { need(1); return data.getUint8(p++); }
    function u16() { need(2); var v = data.getUint16(p); p += 2; return v; }
    function u32() { need(4); var v = data.getUint32(p); p += 4; return v; }
    function chunkID() { need(4); var s = ""; for (var i = 0; i < 4; i++) s += String.fromCharCode(data.getUint8(p++)); return s; }
    function vlq()
    {
        var v = 0, b, n = 0;
        do { b = u8(); v = (v << 7) | (b & 0x7F); } while ((b & 0x80) && ++n < 4);
        return v;
    }
    function text(n)
    {
        need(n);
        var bytes = new Uint8Array(anArrayBuffer, p, n);
        try { return new TextDecoder("utf-8", {fatal: true}).decode(bytes).trim(); }
        catch (e) { return String.fromCharCode.apply(null, bytes).trim(); }
    }

    if (length < 14 || chunkID() !== "MThd")
        throw SBMIDIError("This is not a Standard MIDI File (.mid).");

    var headerLength = u32(),
        format = u16(),
        trackCount = u16(),
        division = u16();

    p = 8 + headerLength;

    if (division & 0x8000)
        throw SBMIDIError("This MIDI file counts time in SMPTE frames, which is not supported. Re-export it with musical (beat-based) timing.");

    if (format > 1)
        throw SBMIDIError("This is a format 2 MIDI file (independent patterns), which is not supported.");

    var result = {division: division, tempos: [], timeSignature: null, title: null, tracks: []};

    for (var t = 0; t < trackCount && p < length; t++)
    {
        // skip any non-track chunks
        var id = chunkID(), chunkLength = u32();

        while (id !== "MTrk")
        {
            p += chunkLength;
            if (p + 8 > length)
                break;
            id = chunkID();
            chunkLength = u32();
        }

        if (id !== "MTrk")
            break;

        var end = Math.min(length, p + chunkLength),
            tick = 0,
            status = 0,
            track = {name: null, instrument: null, notes: []},
            open = {};     // channel * 128 + note -> [start ticks], first in, first out

        while (p < end)
        {
            tick += vlq();

            var b = data.getUint8(p);

            if (b & 0x80)
            {
                status = b;
                p++;
            }
            else if (!status)
                throw SBMIDIError("This MIDI file has a malformed event in track " + (t + 1) + ".");

            if (status === 0xFF)
            {
                var type = u8(), metaLength = vlq(), metaStart = p;

                if (type === 0x51 && metaLength === 3)
                    result.tempos.push({tick: tick, bpm: 60000000 / ((u8() << 16) | (u8() << 8) | u8())});
                else if (type === 0x58 && metaLength >= 2 && !result.timeSignature)
                    result.timeSignature = {numerator: u8(), denominator: Math.pow(2, u8())};
                else if (type === 0x03 && metaLength)
                    track.name = text(metaLength);
                else if (type === 0x04 && metaLength)
                    track.instrument = text(metaLength);
                else if (type === 0x2F)
                    p = end;

                if (p !== end)
                    p = metaStart + metaLength;

                status = 0;     // meta events cancel running status
            }
            else if (status === 0xF0 || status === 0xF7)
            {
                p += vlq();
                status = 0;
            }
            else
            {
                var kind = status & 0xF0,
                    channel = status & 0x0F,
                    a = u8(),
                    v = (kind === 0xC0 || kind === 0xD0) ? 0 : u8(),
                    key = channel * 128 + a;

                if (kind === 0x90 && v > 0)
                {
                    (open[key] || (open[key] = [])).push(tick);
                }
                else if (kind === 0x80 || kind === 0x90)
                {
                    var starts = open[key];

                    if (starts && starts.length)
                        track.notes.push({channel: channel, note: a, start: starts.shift(), end: tick});
                }
            }
        }

        // notes still held when the track ends
        for (var key in open)
            for (var i = 0; i < open[key].length; i++)
                track.notes.push({channel: Math.floor(key / 128), note: key % 128, start: open[key][i], end: tick});

        p = end;
        result.tracks.push(track);
    }

    // in format 1 the first track usually holds the title and no notes
    if (format === 1 && result.tracks.length && !result.tracks[0].notes.length)
        result.title = result.tracks[0].name;

    return result;
}

// --------------------------------------------------------------------------------
// Splitting chords into monophonic lines
// --------------------------------------------------------------------------------

// notes: [{note, start, end}] in steps. Returns an array of lines, highest first.
function SBSplitIntoLines(notes)
{
    // by onset, highest note first within a chord
    notes.sort(function(a, b) { return a.start - b.start || b.note - a.note; });

    var lines = [];     // each: {notes: [], end: step}

    for (var i = 0; i < notes.length; i++)
    {
        var n = notes[i], line = null;

        // the first line that is free by now; a tiny legato overlap still counts as free
        for (var j = 0; j < lines.length; j++)
        {
            var last = lines[j].notes[lines[j].notes.length - 1];

            if (last.start < n.start && lines[j].end - n.start <= SBMIDIStepsPerBeat / 8)
            {
                line = lines[j];
                break;
            }
        }

        if (!line)
        {
            line = {notes: [], end: 0};
            lines.push(line);
        }

        // cut the previous note short if it overlapped
        if (line.notes.length)
        {
            var previous = line.notes[line.notes.length - 1];
            previous.end = Math.min(previous.end, n.start);
        }

        line.notes.push(n);
        line.end = n.end;
    }

    // order lines by average pitch, highest first
    var average = function(line) { return line.notes.reduce(function(s, n) { return s + n.note; }, 0) / line.notes.length; };

    return lines.sort(function(a, b) { return average(b) - average(a); });
}

// --------------------------------------------------------------------------------
// SBScore (MIDI)
// --------------------------------------------------------------------------------

@implementation SBScore (MIDI)

/*!
    Builds a score from the bytes of a .mid file. Throws an Error with a message
    meant for the person if the file cannot be used.
*/
+ (SBScore)scoreWithMIDIData:(JSObject)anArrayBuffer fileName:(CPString)aFileName
{
    var midi = SBParseMIDI(anArrayBuffer),
        ticksPerStep = midi.division / SBMIDIStepsPerBeat,
        groups = [],
        skippedDrums = NO;

    // one group per track and channel (format 0 keeps every channel in one track)
    for (var t = 0; t < midi.tracks.length; t++)
    {
        var track = midi.tracks[t], byChannel = {}, channels = [];

        for (var i = 0; i < track.notes.length; i++)
        {
            var n = track.notes[i];

            if (n.channel === SBMIDIDrumChannel)
            {
                skippedDrums = YES;
                continue;
            }

            if (!byChannel[n.channel])
            {
                byChannel[n.channel] = [];
                channels.push(n.channel);
            }

            var start = Math.round(n.start / ticksPerStep),
                end = Math.max(start + 1, Math.round(n.end / ticksPerStep));

            byChannel[n.channel].push({note: n.note, start: start, end: end});
        }

        for (var c = 0; c < channels.length; c++)
        {
            var named = track.name || track.instrument,
                base = named || (midi.tracks.length > 1 ? "Track " + t : "Channel " + (channels[c] + 1));

            // a named track that plays on several channels
            if (named && channels.length > 1)
                base += " (ch. " + (channels[c] + 1) + ")";

            groups.push({name: base, notes: byChannel[channels[c]]});
        }
    }

    if (!groups.length)
        throw SBMIDIError(skippedDrums ? "This MIDI file only has drums (channel 10), and the synth has no drum voices." : "This MIDI file has no notes.");

    var bpm = midi.tempos.length ? Math.round(midi.tempos[0].bpm) : 120,
        signature = midi.timeSignature || {numerator: 4, denominator: 4},
        stepsPerBar = Math.round(signature.numerator * (4 / signature.denominator) * SBMIDIStepsPerBeat),
        title = midi.title || (aFileName || "MIDI file").replace(/\.(mid|midi|kar)$/i, "").replace(/[_]+/g, " "),
        score = [[SBScore alloc] initWithTitle:title tempo:Math.max(30, Math.min(220, bpm)) stepsPerBeat:SBMIDIStepsPerBeat stepsPerBar:stepsPerBar],
        used = {},
        partCount = 0,
        droppedLines = 0;

    for (var g = 0; g < groups.length; g++)
    {
        var lines = SBSplitIntoLines(groups[g].notes);

        for (var l = 0; l < lines.length; l++)
        {
            if (partCount >= SBMIDIMaximumParts)
            {
                droppedLines++;
                continue;
            }

            var name = groups[g].name + (l ? " " + (l + 1) : "");

            while (used[name] || name === SBScoreNoPart)
                name += "'";

            used[name] = YES;
            partCount++;

            for (var i = 0; i < lines[l].notes.length; i++)
            {
                var n = lines[l].notes[i];
                [score addNote:n.note length:Math.max(1, n.end - n.start) atStep:n.start toPart:name];
            }
        }
    }

    [score finish];
    [score setSubtitle:@"from " + (aFileName || "a MIDI file")];

    // things the person should know about how it will sound
    var remarks = [];

    if (midi.tempos.length > 1 && new Set(midi.tempos.map(function(x) { return Math.round(x.bpm); })).size > 1)
        remarks.push("The file changes tempo; it plays at its opening tempo of " + [score defaultTempo] + " BPM.");
    if (skippedDrums)
        remarks.push("Drums on channel 10 were left out.");
    if (droppedLines)
        remarks.push(droppedLines + " more line" + (droppedLines > 1 ? "s were" : " was") + " left out (limit " + SBMIDIMaximumParts + ").");

    [score setRemark:remarks.join(" ")];

    return score;
}

@end
