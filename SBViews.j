/*
 * SBViews.j
 * Switched-On Bach II
 * Copyright (c) 2023-2026 Daniel Boehringer
 * SPDX-License-Identifier: MIT
 *
 * Interface pieces around the patchbay: the bar backgrounds, the oscilloscope
 * and the inspector that edits the selected module.
 */

@import <AppKit/AppKit.j>
@import "SBModules.j"

SBAccentColor = nil;

function SBColor(aHex)
{
    return [CPColor colorWithHexString:aHex];
}

function SBLabel(aString, aSize, aColor, isBold)
{
    var label = [CPTextField labelWithTitle:aString];
    [label setFont:isBold ? [CPFont boldSystemFontOfSize:aSize] : [CPFont systemFontOfSize:aSize]];
    [label setTextColor:aColor || [CPColor colorWithWhite:0.0 alpha:0.85]];
    [label sizeToFit];
    return label;
}

// SVG icons as data URLs, so the app ships without image files
function SBIcon(aPathData, aColor)
{
    var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16"><path fill="' + (aColor || "#1F1F1F") + '" d="' + aPathData + '"/></svg>';
    return [[CPImage alloc] initWithContentsOfFile:"data:image/svg+xml;base64," + btoa(svg) size:CGSizeMake(16, 16)];
}

SBIconPlay   = "M4 2.5v11l9.5-5.5z";
SBIconStop   = "M3.5 3.5h9v9h-9z";
SBIconRewind = "M3 3h2v10H3zM14 3v10L6 8z";
SBIconPlus   = "M7 3h2v4h4v2H9v4H7V9H3V7h4z";
SBIconTrash  = "M6 2h4l.5 1H13v1.5H3V3h2.5zM4 6h8l-.7 8H4.7z";
SBIconMusic  = "M10.5 1.5h4.5v3h-3v8a2.75 2.75 0 1 1-1.5-2.45z";

// --------------------------------------------------------------------------------
// SBBarView - flat bar with a hairline edge
// --------------------------------------------------------------------------------

@implementation SBBarView : CPView
{
    BOOL    _lineAtBottom   @accessors(property=lineAtBottom);
}

- (void)drawRect:(CGRect)aRect
{
    var b = [self bounds];

    [SBColor(@"FBFBFC") setFill];
    [CPBezierPath fillRect:b];

    [[CPColor colorWithWhite:0.0 alpha:0.12] setFill];
    [CPBezierPath fillRect:CGRectMake(0, _lineAtBottom ? CGRectGetMaxY(b) - 1 : 0, CGRectGetWidth(b), 1)];
}

@end

// --------------------------------------------------------------------------------
// SBSidebarView - inspector background with a hairline on its left edge
// --------------------------------------------------------------------------------

@implementation SBSidebarView : CPView

- (void)drawRect:(CGRect)aRect
{
    var b = [self bounds];

    [SBColor(@"FBFBFC") setFill];
    [CPBezierPath fillRect:b];
    [[CPColor colorWithWhite:0.0 alpha:0.12] setFill];
    [CPBezierPath fillRect:CGRectMake(0, 0, 1, CGRectGetHeight(b))];
}

@end

// --------------------------------------------------------------------------------
// SBScopeView - oscilloscope with the spectrum glowing behind the trace
// --------------------------------------------------------------------------------

@implementation SBScopeView : CPView
{
    JSObject    _analyser   @accessors(property=analyser);
    JSObject    _wave;
    JSObject    _spectrum;
}

- (void)drawRect:(CGRect)aRect
{
    var ctx = [[CPGraphicsContext currentContext] graphicsPort],
        b = CGRectInset([self bounds], 0.5, 0.5),
        w = CGRectGetWidth(b),
        h = CGRectGetHeight(b),
        mid = b.origin.y + h / 2,
        panel = [CPBezierPath bezierPathWithRoundedRect:b xRadius:8 yRadius:8];

    [SBColor(@"1B1D22") setFill];
    [panel fill];

    CGContextSaveGState(ctx);
    [panel addClip];

    // graticule
    CGContextSetFillColor(ctx, [CPColor colorWithWhite:1.0 alpha:0.06]);
    for (var i = 1; i < 8; i++)
        CGContextFillRect(ctx, CGRectMake(b.origin.x + Math.round(w * i / 8), b.origin.y, 1, h));
    for (var j = 1; j < 4; j++)
        CGContextFillRect(ctx, CGRectMake(b.origin.x, b.origin.y + Math.round(h * j / 4), w, 1));

    if (!_analyser)
    {
        CGContextSetFillColor(ctx, [SBAccentColor colorWithAlphaComponent:0.6]);
        CGContextFillRect(ctx, CGRectMake(b.origin.x, mid, w, 1.5));
        CGContextRestoreGState(ctx);
        return;
    }

    var n = _analyser.fftSize;

    if (!_wave || _wave.length !== n)
    {
        _wave = new Float32Array(n);
        _spectrum = new Uint8Array(_analyser.frequencyBinCount);
    }

    _analyser.getFloatTimeDomainData(_wave);
    _analyser.getByteFrequencyData(_spectrum);

    // spectrum: log-spaced bars, 40 Hz .. 12 kHz
    var bars = 48,
        nyquist = _analyser.context.sampleRate / 2,
        barWidth = w / bars;

    for (var k = 0; k < bars; k++)
    {
        var f = 40 * Math.pow(12000 / 40, k / bars),
            bin = Math.min(_spectrum.length - 1, Math.round(f / nyquist * _spectrum.length)),
            v = _spectrum[bin] / 255,
            bh = v * h * 0.9;

        CGContextSetFillColor(ctx, [CPColor colorWithRed:0.97 green:0.65 blue:0.1 alpha:0.10 + 0.25 * v]);
        CGContextFillRect(ctx, CGRectMake(b.origin.x + k * barWidth + 1, CGRectGetMaxY(b) - bh, barWidth - 2, bh));
    }

    // trace, triggered on a rising zero crossing so it stands still
    var start = 0;

    for (var i = 1; i < n / 2; i++)
        if (_wave[i - 1] < 0 && _wave[i] >= 0)
        {
            start = i;
            break;
        }

    var span = Math.min(n - start, 1024),
        gain = h * 0.42;

    CGContextBeginPath(ctx);

    for (var i = 0; i < span; i += 2)
    {
        var x = b.origin.x + (i / span) * w,
            y = mid - Math.max(-1, Math.min(1, _wave[start + i] * 1.6)) * gain;

        if (i === 0)
            CGContextMoveToPoint(ctx, x, y);
        else
            CGContextAddLineToPoint(ctx, x, y);
    }

    CGContextSetShadowWithColor(ctx, CGSizeMake(0, 0), 6, SBAccentColor);
    CGContextSetStrokeColor(ctx, SBColor(@"5AA9FF"));
    CGContextSetLineWidth(ctx, 1.6);
    CGContextStrokePath(ctx);

    CGContextRestoreGState(ctx);
}

@end

// --------------------------------------------------------------------------------
// SBInspector - edits the parameters of the selected module
// --------------------------------------------------------------------------------

@implementation SBInspector : CPView
{
    id          _module;
    id          _delegate       @accessors(property=delegate);
    JSObject    _valueLabels;
    CPArray     _legendModules;
}

var SBInspectorMargin = 20.0;

- (void)showModule:(id)aModule
{
    _module = aModule;
    [self _rebuild];
}

- (id)module
{
    return _module;
}

- (void)showOverviewWithCount:(int)aCount
{
    _module = nil;
    [self _clear];

    var y = SBInspectorMargin,
        width = CGRectGetWidth([self bounds]) - 2 * SBInspectorMargin;

    if (aCount > 1)
    {
        var title = SBLabel(aCount + " modules selected", 15, nil, YES);
        [title setFrameOrigin:CGPointMake(SBInspectorMargin, y)];
        [self addSubview:title];
        y += 28;

        y = [self _addParagraph:@"Drag any of them to move the group, or press Delete to remove them together." atY:y width:width];
        return;
    }

    var title = SBLabel(@"Patchbay", 15, nil, YES);
    [title setFrameOrigin:CGPointMake(SBInspectorMargin, y)];
    [self addSubview:title];
    y += 28;

    y = [self _addParagraph:@"Select a module to shape its sound. Drag from an output on the right of a module to an input on the left of another to patch a cable; drag a plugged input away to pull the cable out." atY:y width:width];
    y += 14;

    var section = SBLabel(@"Cable colours", 11, [CPColor colorWithWhite:0.0 alpha:0.5], YES);
    [section setFrameOrigin:CGPointMake(SBInspectorMargin, y)];
    [self addSubview:section];
    y += 24;

    var signals = [SBSignalAudio, SBSignalCV, SBSignalPitch, SBSignalGate],
        notes = {"audio": "Sound, between sources, filters and effects",
                 "cv": "Modulation from envelopes and LFOs",
                 "pitch": "Which note to play, from a sequencer",
                 "gate": "When a note starts and stops"};

    for (var i = 0; i < signals.length; i++)
    {
        var swatch = [[SBSwatchView alloc] initWithFrame:CGRectMake(SBInspectorMargin, y + 2, 22, 12)];
        [swatch setColor:[SBModules colorForSignal:signals[i]]];
        [self addSubview:swatch];

        var name = SBLabel([SBModules nameForSignal:signals[i]], 12, nil, YES);
        [name setFrameOrigin:CGPointMake(SBInspectorMargin + 32, y - 1)];
        [self addSubview:name];

        var note = SBLabel(notes[signals[i]], 11, [CPColor colorWithWhite:0.0 alpha:0.55], NO);
        [note setFrameOrigin:CGPointMake(SBInspectorMargin + 32, y + 15)];
        [self addSubview:note];

        y += 40;
    }

    y += 6;
    [self _addParagraph:@"Pitch and gate only plug into pitch and gate inputs. Audio and control voltage are both voltages: you may patch one into the other." atY:y width:width];
}

- (void)_clear
{
    [[self subviews] makeObjectsPerformSelector:@selector(removeFromSuperview)];
    _valueLabels = {};
}

- (float)_addParagraph:(CPString)aText atY:(float)y width:(float)aWidth
{
    var text = [[CPTextField alloc] initWithFrame:CGRectMake(SBInspectorMargin, y, aWidth, 10)];
    [text setStringValue:aText];
    [text setFont:[CPFont systemFontOfSize:12]];
    [text setTextColor:[CPColor colorWithWhite:0.0 alpha:0.62]];
    [text setLineBreakMode:CPLineBreakByWordWrapping];
    [text setEditable:NO];
    [text setBezeled:NO];
    [text setDrawsBackground:NO];

    var size = [aText sizeWithFont:[CPFont systemFontOfSize:12] inWidth:aWidth - 4];
    [text setFrameSize:CGSizeMake(aWidth, size.height + 6)];
    [self addSubview:text];

    return y + size.height + 6;
}

- (void)_rebuild
{
    [self _clear];

    if (!_module)
        return;

    var def = [SBModules definitionForModule:_module],
        accent = [SBModules colorForKind:[_module valueForKey:@"kind"]],
        width = CGRectGetWidth([self bounds]) - 2 * SBInspectorMargin,
        y = SBInspectorMargin;

    var swatch = [[SBSwatchView alloc] initWithFrame:CGRectMake(SBInspectorMargin, y + 3, 12, 12)];
    [swatch setColor:accent];
    [swatch setRound:YES];
    [self addSubview:swatch];

    var title = SBLabel([_module valueForKey:@"title"], 15, nil, YES);
    [title setFrameOrigin:CGPointMake(SBInspectorMargin + 20, y - 1)];
    [self addSubview:title];

    var subtitle = SBLabel([_module valueForKey:@"subtitle"], 12, accent, NO);
    [subtitle setFrameOrigin:CGPointMake(SBInspectorMargin + 28 + CGRectGetWidth([title frame]), y + 2)];
    [self addSubview:subtitle];
    y += 26;

    y = [self _addParagraph:def.summary atY:y width:width];
    y += 12;

    // hairline
    var rule = [[CPView alloc] initWithFrame:CGRectMake(SBInspectorMargin, y, width, 1)];
    [rule setBackgroundColor:[CPColor colorWithWhite:0.0 alpha:0.08]];
    [self addSubview:rule];
    y += 16;

    for (var i = 0; i < def.params.length; i++)
        y = [self _addParam:def.params[i] atY:y width:width];
}

- (float)_addParam:(JSObject)aParam atY:(float)y width:(float)aWidth
{
    var value = [_module valueForKey:aParam.key],
        label = SBLabel(aParam.label, 12, [CPColor colorWithWhite:0.0 alpha:0.72], NO);

    if (aParam.type === "popup")
    {
        [label setFrameOrigin:CGPointMake(SBInspectorMargin, y + 4)];
        [self addSubview:label];

        var options = [_delegate respondsToSelector:@selector(inspector:optionsForParam:ofModule:)] ?
                          [_delegate inspector:self optionsForParam:aParam ofModule:_module] : aParam.options;

        var popup = [[CPPopUpButton alloc] initWithFrame:CGRectMake(SBInspectorMargin + 92, y, aWidth - 92, 25) pullsDown:NO];
        [popup addItemsWithTitles:options];
        [popup selectItemWithTitle:value];
        [popup setTarget:self];
        [popup setAction:@selector(_popupChanged:)];
        popup._sbParam = aParam;
        [self addSubview:popup];

        return y + 40;
    }

    [label setFrameOrigin:CGPointMake(SBInspectorMargin, y)];
    [self addSubview:label];

    var valueLabel = SBLabel(SBFormatValue(value, aParam.unit), 12, [CPColor colorWithWhite:0.0 alpha:0.9], YES);
    [valueLabel setAlignment:CPRightTextAlignment];
    [valueLabel setFrame:CGRectMake(SBInspectorMargin + aWidth - 100, y, 100, CGRectGetHeight([valueLabel frame]))];
    [self addSubview:valueLabel];
    _valueLabels[aParam.key] = valueLabel;

    var slider = [[CPSlider alloc] initWithFrame:CGRectMake(SBInspectorMargin - 2, y + 20, aWidth + 4, 24)];
    [slider setMinValue:0];
    [slider setMaxValue:1];
    [slider setContinuous:YES];
    [slider setDoubleValue:[SBInspector _positionForValue:value param:aParam]];
    [slider setTarget:self];
    [slider setAction:@selector(_sliderChanged:)];
    slider._sbParam = aParam;
    [self addSubview:slider];

    return y + 54;
}

// sliders run 0..1; log parameters (frequencies, times) are spread evenly per octave
+ (float)_positionForValue:(float)aValue param:(JSObject)p
{
    if (p.log)
        return Math.log(aValue / p.min) / Math.log(p.max / p.min);

    return (aValue - p.min) / (p.max - p.min);
}

+ (float)_valueForPosition:(float)aPosition param:(JSObject)p
{
    var v = p.log ? p.min * Math.pow(p.max / p.min, aPosition) : p.min + aPosition * (p.max - p.min);

    if (p.step)
        v = Math.round(v / p.step) * p.step;

    return v;
}

- (void)_sliderChanged:(id)sender
{
    var p = sender._sbParam,
        value = [SBInspector _valueForPosition:[sender doubleValue] param:p];

    [_valueLabels[p.key] setStringValue:SBFormatValue(value, p.unit)];
    [_delegate inspector:self setValue:value forKey:p.key ofModule:_module];
}

- (void)_popupChanged:(id)sender
{
    [_delegate inspector:self setValue:[sender titleOfSelectedItem] forKey:sender._sbParam.key ofModule:_module];
}

@end

// --------------------------------------------------------------------------------
// SBSwatchView - colour chip for the legend and the inspector header
// --------------------------------------------------------------------------------

@implementation SBSwatchView : CPView
{
    CPColor     _color      @accessors(property=color);
    BOOL        _round      @accessors(property=round);
}

- (void)drawRect:(CGRect)aRect
{
    var b = [self bounds],
        path = _round ? [CPBezierPath bezierPathWithOvalInRect:b]
                      : [CPBezierPath bezierPathWithRoundedRect:CGRectInset(b, 0, 3) xRadius:3 yRadius:3];

    [_color setFill];
    [path fill];
}

@end
