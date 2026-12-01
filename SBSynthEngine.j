/*
 * SBSynthEngine.j
 * Switched-On Bach II
 * Copyright (c) 2023-2026 Daniel Boehringer
 * SPDX-License-Identifier: MIT
 *
 * Turns the patch on the patchbay into a Web Audio graph and plays the score
 * through it.
 *
 *  - audio and CV cables are real Web Audio connections: an envelope is a
 *    ConstantSourceNode whose offset is shaped in time, and it modulates the
 *    AudioParams of filters and amplifiers sample-accurately;
 *  - pitch and gate cables carry timestamped events, scheduled ahead of time
 *    with the usual look-ahead scheduler so timing never depends on the UI.
 */

@import <Foundation/Foundation.j>
@import "SBModules.j"
@import "SBScore.j"

var SBLookAhead     = 0.12,     // seconds scheduled in advance
    SBTimerInterval = 25;       // ms between scheduler runs

var SBWaveTypes = {"Sawtooth": "sawtooth", "Square": "square", "Triangle": "triangle", "Sine": "sine"};

// --------------------------------------------------------------------------------
// Runtime modules: small JS objects wrapping Web Audio nodes
// --------------------------------------------------------------------------------
//
// Each builder returns
//   inputs:  label -> {node}            (audio/cv: an AudioNode to connect into)
//            label -> {event: fn}       (pitch/gate: a handler)
//   outputs: label -> {node}            (audio/cv)
//            label -> {events: true}    (pitch/gate)
//   set(key, value)                     live parameter change
//   patched(connectedInputLabels)       called once after all cables are made
//   dispose()

function SBParam(aModule, aKey)
{
    return [aModule valueForKey:aKey];
}

function SBRamp(aParam, aValue, aContext)
{
    aParam.setTargetAtTime(aValue, aContext.currentTime, 0.015);
}

var SBBuilders = {

    sequencer: function(ctx, m)
    {
        return {
            inputs: {},
            outputs: {"Pitch": {events: true}, "Gate": {events: true}},
            set: function() {},
            patched: function() {},
            dispose: function() {}
        };
    },

    oscillator: function(ctx, m)
    {
        var out = ctx.createGain(),
            fm = ctx.createGain(),
            oscs = [ctx.createOscillator(), ctx.createOscillator()],
            twinGain = ctx.createGain(),
            base = 110.0,
            rt = {};

        out.gain.value = 0.5;
        oscs[0].connect(out);
        oscs[1].connect(twinGain);
        twinGain.connect(out);

        oscs.forEach(function(o) { fm.connect(o.detune); o.start(); });

        function multiplier()
        {
            return Math.pow(2, SBParam(m, "octave"));
        }

        function applyDetune()
        {
            var fine = SBParam(m, "fine"), spread = SBParam(m, "spread");
            SBRamp(oscs[0].detune, fine - spread / 2, ctx);
            SBRamp(oscs[1].detune, fine + spread / 2, ctx);
            SBRamp(twinGain.gain, spread > 0 ? 1 : 0, ctx);
        }

        rt.set = function(key, value)
        {
            if (key === "wave")
                oscs.forEach(function(o) { o.type = SBWaveTypes[value]; });
            else if (key === "fine" || key === "spread")
                applyDetune();
            else if (key === "octave")
                oscs.forEach(function(o) { SBRamp(o.frequency, base * multiplier(), ctx); });
            else if (key === "fmDepth")
                SBRamp(fm.gain, value, ctx);
        };

        rt.inputs = {
            "Pitch": {event: function(freq, time)
            {
                base = freq;
                var glide = SBParam(m, "glide"),
                    f = freq * multiplier();

                oscs.forEach(function(o)
                {
                    o.frequency.cancelScheduledValues(time);
                    if (glide > 0.001)
                        o.frequency.setTargetAtTime(f, time, glide / 3);
                    else
                        o.frequency.setValueAtTime(f, time);
                });
            }},
            "FM": {node: fm}
        };
        rt.outputs = {"Out": {node: out}};
        rt.patched = function() {};
        rt.dispose = function()
        {
            oscs.forEach(function(o) { try { o.stop(); } catch (e) {} o.disconnect(); });
            [out, fm, twinGain].forEach(function(n) { n.disconnect(); });
        };

        oscs.forEach(function(o) { o.type = SBWaveTypes[SBParam(m, "wave")]; o.frequency.value = base * multiplier(); });
        oscs[0].detune.value = SBParam(m, "fine") - SBParam(m, "spread") / 2;
        oscs[1].detune.value = SBParam(m, "fine") + SBParam(m, "spread") / 2;
        twinGain.gain.value = SBParam(m, "spread") > 0 ? 1 : 0;
        fm.gain.value = SBParam(m, "fmDepth");

        return rt;
    },

    noise: function(ctx, m)
    {
        var length = ctx.sampleRate * 2,
            buffer = ctx.createBuffer(1, length, ctx.sampleRate),
            data = buffer.getChannelData(0);

        for (var i = 0; i < length; i++)
            data[i] = Math.random() * 2 - 1;

        var src = ctx.createBufferSource(), out = ctx.createGain();
        src.buffer = buffer;
        src.loop = true;
        src.connect(out);
        src.start();
        out.gain.value = SBParam(m, "level");

        return {
            inputs: {},
            outputs: {"Out": {node: out}},
            set: function(key, value) { SBRamp(out.gain, value, ctx); },
            patched: function() {},
            dispose: function() { try { src.stop(); } catch (e) {} src.disconnect(); out.disconnect(); }
        };
    },

    filter: function(ctx, m)
    {
        // two cascaded 12 dB biquads = 24 dB/octave; resonance lives on the second stage
        var input = ctx.createGain(),
            a = ctx.createBiquadFilter(),
            b = ctx.createBiquadFilter(),
            mod = ctx.createGain();

        a.type = b.type = "lowpass";
        a.Q.value = 0.5;
        input.connect(a);
        a.connect(b);
        mod.connect(a.frequency);
        mod.connect(b.frequency);

        a.frequency.value = b.frequency.value = SBParam(m, "cutoff");
        b.Q.value = SBParam(m, "resonance");
        mod.gain.value = SBParam(m, "modAmount");

        return {
            inputs: {"In": {node: input}, "Cutoff": {node: mod}},
            outputs: {"Out": {node: b}},
            set: function(key, value)
            {
                if (key === "cutoff") { SBRamp(a.frequency, value, ctx); SBRamp(b.frequency, value, ctx); }
                else if (key === "resonance") SBRamp(b.Q, value, ctx);
                else if (key === "modAmount") SBRamp(mod.gain, value, ctx);
            },
            patched: function() {},
            dispose: function() { [input, a, b, mod].forEach(function(n) { n.disconnect(); }); }
        };
    },

    envelope: function(ctx, m)
    {
        var env = ctx.createConstantSource();
        env.offset.value = 0;
        env.start();

        return {
            inputs: {"Gate": {event: function(time, duration)
            {
                // setTargetAtTime glides from wherever the contour is, so a
                // re-trigger during the release never clicks
                var A = SBParam(m, "attack"), D = SBParam(m, "decay"),
                    S = SBParam(m, "sustain"), R = SBParam(m, "release"),
                    p = env.offset,
                    peakAt = time + A,
                    releaseAt = Math.max(time + duration, peakAt);

                p.cancelScheduledValues(time);
                p.setTargetAtTime(1.0, time, A / 3 + 0.0005);
                p.setTargetAtTime(S, peakAt, D / 3 + 0.0005);
                p.setTargetAtTime(0.0, releaseAt, R / 3 + 0.0005);
            }}},
            outputs: {"Env": {node: env}},
            set: function() {},
            patched: function() {},
            dispose: function() { try { env.stop(); } catch (e) {} env.disconnect(); }
        };
    },

    lfo: function(ctx, m)
    {
        var osc = ctx.createOscillator(), depth = ctx.createGain();
        osc.type = SBWaveTypes[SBParam(m, "wave")];
        osc.frequency.value = SBParam(m, "rate");
        depth.gain.value = SBParam(m, "depth");
        osc.connect(depth);
        osc.start();

        return {
            inputs: {},
            outputs: {"CV": {node: depth}},
            set: function(key, value)
            {
                if (key === "wave") osc.type = SBWaveTypes[value];
                else if (key === "rate") SBRamp(osc.frequency, value, ctx);
                else if (key === "depth") SBRamp(depth.gain, value, ctx);
            },
            patched: function() {},
            dispose: function() { try { osc.stop(); } catch (e) {} osc.disconnect(); depth.disconnect(); }
        };
    },

    amplifier: function(ctx, m)
    {
        var vca = ctx.createGain(), cv = ctx.createGain(), hasCV = false;

        cv.gain.value = SBParam(m, "level");
        cv.connect(vca.gain);

        return {
            inputs: {"In": {node: vca}, "CV": {node: cv}},
            outputs: {"Out": {node: vca}},
            set: function(key, value)
            {
                SBRamp(cv.gain, value, ctx);
                if (!hasCV) SBRamp(vca.gain, value, ctx);
            },
            // a VCA without control voltage is simply open at its level
            patched: function(connected)
            {
                hasCV = connected.indexOf("CV") >= 0;
                vca.gain.value = hasCV ? 0 : SBParam(m, "level");
            },
            dispose: function() { vca.disconnect(); cv.disconnect(); }
        };
    },

    mixer: function(ctx, m)
    {
        var out = ctx.createGain(), inputs = {}, chans = {};

        for (var i = 1; i <= 4; i++)
        {
            var g = ctx.createGain();
            g.gain.value = SBParam(m, "level" + i);
            g.connect(out);
            inputs["In " + i] = {node: g};
            chans["level" + i] = g;
        }

        return {
            inputs: inputs,
            outputs: {"Out": {node: out}},
            set: function(key, value) { if (chans[key]) SBRamp(chans[key].gain, value, ctx); },
            patched: function() {},
            dispose: function() { out.disconnect(); for (var k in chans) chans[k].disconnect(); }
        };
    },

    echo: function(ctx, m)
    {
        var input = ctx.createGain(), out = ctx.createGain(),
            dry = ctx.createGain(), wet = ctx.createGain(),
            delay = ctx.createDelay(2.0), fb = ctx.createGain(), tone = ctx.createBiquadFilter();

        tone.type = "lowpass";
        tone.frequency.value = 3200;
        input.connect(dry); dry.connect(out);
        input.connect(delay); delay.connect(tone); tone.connect(fb); fb.connect(delay);
        tone.connect(wet); wet.connect(out);

        function mix(v) { return [Math.cos(v * Math.PI / 2), Math.sin(v * Math.PI / 2)]; }

        delay.delayTime.value = SBParam(m, "time");
        fb.gain.value = SBParam(m, "feedback");
        var g = mix(SBParam(m, "mix"));
        dry.gain.value = g[0]; wet.gain.value = g[1];

        return {
            inputs: {"In": {node: input}},
            outputs: {"Out": {node: out}},
            set: function(key, value)
            {
                if (key === "time") delay.delayTime.setTargetAtTime(value, ctx.currentTime, 0.08);
                else if (key === "feedback") SBRamp(fb.gain, value, ctx);
                else if (key === "mix") { var g = mix(value); SBRamp(dry.gain, g[0], ctx); SBRamp(wet.gain, g[1], ctx); }
            },
            patched: function() {},
            dispose: function() { [input, out, dry, wet, delay, fb, tone].forEach(function(n) { n.disconnect(); }); }
        };
    },

    hall: function(ctx, m)
    {
        var input = ctx.createGain(), out = ctx.createGain(),
            dry = ctx.createGain(), wet = ctx.createGain(),
            verb = ctx.createConvolver(), pending = null;

        function impulse(seconds)
        {
            var rate = ctx.sampleRate, length = Math.floor(rate * seconds),
                buf = ctx.createBuffer(2, length, rate);

            for (var c = 0; c < 2; c++)
            {
                var d = buf.getChannelData(c);
                for (var i = 0; i < length; i++)
                {
                    var t = i / length;
                    // early reflections thin out, tail decays exponentially
                    d[i] = (Math.random() * 2 - 1) * Math.pow(1 - t, 3.2) * (i < rate * 0.004 ? 0 : 1);
                }
            }
            return buf;
        }

        function mix(v) { return [Math.cos(v * Math.PI / 2), Math.sin(v * Math.PI / 2) * 0.8]; }

        verb.buffer = impulse(SBParam(m, "size"));
        input.connect(dry); dry.connect(out);
        input.connect(verb); verb.connect(wet); wet.connect(out);
        var g = mix(SBParam(m, "mix"));
        dry.gain.value = g[0]; wet.gain.value = g[1];

        return {
            inputs: {"In": {node: input}},
            outputs: {"Out": {node: out}},
            set: function(key, value)
            {
                if (key === "mix") { var g = mix(value); SBRamp(dry.gain, g[0], ctx); SBRamp(wet.gain, g[1], ctx); }
                else if (key === "size")
                {
                    // rebuilding the impulse is costly: only after the slider rests
                    clearTimeout(pending);
                    pending = setTimeout(function() { verb.buffer = impulse(value); }, 150);
                }
            },
            patched: function() {},
            dispose: function() { clearTimeout(pending); [input, out, dry, wet, verb].forEach(function(n) { n.disconnect(); }); }
        };
    },

    output: function(ctx, m, engine)
    {
        var vol = ctx.createGain();
        vol.gain.value = SBParam(m, "volume");
        vol.connect(engine._bus);

        return {
            inputs: {"In": {node: vol}},
            outputs: {},
            set: function(key, value) { SBRamp(vol.gain, value, ctx); },
            patched: function() {},
            dispose: function() { vol.disconnect(); }
        };
    }
};

// --------------------------------------------------------------------------------
// SBSynthEngine
// --------------------------------------------------------------------------------

@implementation SBSynthEngine : CPObject
{
    JSObject    _context;
    JSObject    _bus;
    JSObject    _master;
    JSObject    _analyser;

    JSObject    _runtimes;      // uid -> runtime
    JSObject    _eventRoutes;   // uid -> {Pitch: [handler], Gate: [handler]}
    CPArray     _modules;

    SBScore     _score          @accessors(readonly, property=score);
    float       _tempo          @accessors(property=tempo);
    BOOL        _loops          @accessors(property=loops);
    float       _masterVolume;

    BOOL        _isPlaying;
    int         _nextStep;
    float       _nextStepTime;
    JSObject    _timer;
    JSObject    _timeline;      // [{step, time}] for the position display
    JSObject    _activity;      // uid -> time of the last gate, for the activity lights

    id          _delegate       @accessors(property=delegate);
}

- (id)init
{
    if (self = [super init])
    {
        _runtimes = {};
        _eventRoutes = {};
        _modules = [];
        _timeline = [];
        _activity = {};
        _tempo = 66;
        _loops = YES;
        _masterVolume = 0.8;
        _nextStep = 0;
    }

    return self;
}

+ (BOOL)isSupported
{
    return !!(window.AudioContext || window.webkitAudioContext);
}

// Browsers only allow audio after a user gesture, so the context is made lazily
- (BOOL)_ensureContext
{
    if (_context)
        return YES;

    var AC = window.AudioContext || window.webkitAudioContext;

    if (!AC)
        return NO;

    _context = new AC({latencyHint: "interactive"});

    // bus -> soft limiter -> master -> analyser -> speakers
    _bus = _context.createGain();
    var limiter = _context.createDynamicsCompressor();
    limiter.threshold.value = -10;
    limiter.knee.value = 6;
    limiter.ratio.value = 12;
    limiter.attack.value = 0.003;
    limiter.release.value = 0.2;

    _master = _context.createGain();
    _master.gain.value = _masterVolume;
    _analyser = _context.createAnalyser();
    _analyser.fftSize = 2048;
    _analyser.smoothingTimeConstant = 0.75;

    _bus.connect(limiter);
    limiter.connect(_master);
    _master.connect(_analyser);
    _analyser.connect(_context.destination);

    [self _buildGraph];

    return YES;
}

- (JSObject)analyser
{
    return _analyser;
}

- (BOOL)isPlaying
{
    return _isPlaying;
}

- (void)setMasterVolume:(float)aVolume
{
    _masterVolume = aVolume;

    if (_master)
        _master.gain.setTargetAtTime(aVolume, _context.currentTime, 0.02);
}

// --------------------------------------------------------------------------------
// Patch -> graph
// --------------------------------------------------------------------------------

- (void)setModules:(CPArray)someModules
{
    _modules = [someModules copy];
    [self rebuild];
}

- (void)rebuild
{
    if (_context)
        [self _buildGraph];
}

- (void)_buildGraph
{
    // tear down
    for (var uid in _runtimes)
        _runtimes[uid].dispose();

    _runtimes = {};
    _eventRoutes = {};

    var present = {};

    // build every module
    for (var i = 0; i < [_modules count]; i++)
    {
        var m = _modules[i],
            builder = SBBuilders[[m valueForKey:@"kind"]];

        if (!builder)
            continue;

        _runtimes[[m valueForKey:@"uid"]] = builder(_context, m, self);
        present[[m valueForKey:@"uid"]] = m;
    }

    var connectedInputs = {};

    // follow every cable
    for (var i = 0; i < [_modules count]; i++)
    {
        var source = _modules[i],
            sourceRT = _runtimes[[source valueForKey:@"uid"]],
            outputs = [source valueForKey:@"outputs"] || [];

        if (!sourceRT)
            continue;

        for (var j = 0; j < [outputs count]; j++)
        {
            var outHole = outputs[j],
                outLabel = [outHole valueForKey:@"label"],
                out = sourceRT.outputs[outLabel],
                laces = [outHole valueForKey:@"laces"] || [];

            for (var k = 0; k < [laces count]; k++)
            {
                var inHole = laces[k],
                    dest = [inHole valueForKey:@"data"];

                // cable left dangling by a deleted module
                if (!dest || !present[[dest valueForKey:@"uid"]])
                    continue;

                var destUID = [dest valueForKey:@"uid"],
                    inLabel = [inHole valueForKey:@"label"],
                    input = _runtimes[destUID].inputs[inLabel];

                if (!out || !input)
                    continue;

                if (out.node && input.node)
                {
                    out.node.connect(input.node);
                }
                else if (out.events && input.event)
                {
                    var routes = _eventRoutes[[source valueForKey:@"uid"]] || (_eventRoutes[[source valueForKey:@"uid"]] = {});
                    (routes[outLabel] || (routes[outLabel] = [])).push({handler: input.event, uid: destUID});
                }
                else
                    continue;

                (connectedInputs[destUID] || (connectedInputs[destUID] = [])).push(inLabel);
            }
        }
    }

    for (var uid in _runtimes)
        _runtimes[uid].patched(connectedInputs[uid] || []);
}

// live knob change, no rebuild
- (void)module:(id)aModule didChangeValue:(id)aValue forKey:(CPString)aKey
{
    var rt = _runtimes[[aModule valueForKey:@"uid"]];

    if (rt)
        rt.set(aKey, aValue);
}

// --------------------------------------------------------------------------------
// Transport
// --------------------------------------------------------------------------------

- (BOOL)play
{
    if (_isPlaying)
        return YES;

    if (![self _ensureContext])
        return NO;

    if (_context.state === "suspended")
        _context.resume();

    if (_nextStep >= [_score numberOfSteps])
        _nextStep = 0;

    _isPlaying = YES;
    _nextStepTime = _context.currentTime + 0.08;
    _timeline = [];

    var engine = self;
    _timer = setInterval(function() { [engine _schedule]; }, SBTimerInterval);
    [self _schedule];

    return YES;
}

- (void)stop
{
    if (!_isPlaying)
        return;

    _isPlaying = NO;
    clearInterval(_timer);
    _timer = nil;

    // close every gate now and silence the tails by rebuilding the voices
    [self _buildGraph];
}

- (void)setScore:(SBScore)aScore
{
    _score = aScore;
    _nextStep = 0;
    _timeline = [];
    _activity = {};
}

- (void)rewind
{
    _nextStep = 0;
    _timeline = [];

    if (_isPlaying)
    {
        [self _buildGraph];
        _nextStepTime = _context.currentTime + 0.08;
    }
}

- (float)_stepDuration
{
    return 60.0 / _tempo / [_score stepsPerBeat];
}

- (void)_schedule
{
    var horizon = _context.currentTime + SBLookAhead;

    while (_nextStepTime < horizon)
    {
        [self _playStep:_nextStep atTime:_nextStepTime];
        _timeline.push({step: _nextStep, time: _nextStepTime});

        _nextStepTime += [self _stepDuration];
        _nextStep++;

        if (_nextStep >= [_score numberOfSteps])
        {
            if (_loops)
                _nextStep = 0;
            else
            {
                var engine = self;
                setTimeout(function() { [engine stop]; [[engine delegate] engineDidFinishPlaying:engine]; }, 2500);
                clearInterval(_timer);
                break;
            }
        }
    }

    if (_timeline.length > 64)
        _timeline.splice(0, _timeline.length - 64);
}

- (void)_playStep:(int)aStep atTime:(float)aTime
{
    var stepDuration = [self _stepDuration];

    for (var i = 0; i < [_modules count]; i++)
    {
        var m = _modules[i];

        if ([m valueForKey:@"kind"] !== @"sequencer")
            continue;

        var note = [_score noteAtStep:aStep inPart:[m valueForKey:@"part"]];

        if (!note)
            continue;

        var uid = [m valueForKey:@"uid"],
            routes = _eventRoutes[uid] || {},
            freq = SBMidiToFrequency(note.note + 12 * [m valueForKey:@"octave"]),
            duration = note.length * stepDuration,
            // the gate length knob shortens a note by a share of at most one beat,
            // so short notes are detached and long ones stay nearly legato
            gate = duration - (1 - [m valueForKey:@"gateLength"]) * Math.min(duration, stepDuration * [_score stepsPerBeat]);

        (routes["Pitch"] || []).forEach(function(r) { r.handler(freq, aTime); });
        (routes["Gate"] || []).forEach(function(r) { r.handler(aTime, gate); _activity[r.uid] = aTime; });
        _activity[uid] = aTime;
    }
}

// the step that is sounding right now (not the one being scheduled)
- (int)currentStep
{
    if (!_context || !_timeline.length)
        return _nextStep || 0;

    var now = _context.currentTime, step = _timeline[0].step;

    for (var i = 0; i < _timeline.length && _timeline[i].time <= now; i++)
        step = _timeline[i].step;

    return step;
}

// 0..1, how recently a module received or sent a note
- (float)activityForModule:(id)aModule
{
    if (!_context || !_isPlaying)
        return 0;

    var t = _activity[[aModule valueForKey:@"uid"]];

    if (t === undefined)
        return 0;

    var age = _context.currentTime - t;

    return age < 0 ? 0 : Math.max(0, 1 - age / 0.18);
}

@end
