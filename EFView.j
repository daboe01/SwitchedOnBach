//  EFView.j
//  SPDX-License-Identifier: BSD-3-Clause AND MIT
//  Original EFLaceView (c) 2006 Edouard FISCHER under the BSD licence below;
//  Cappuccino port and changes (c) 2023-2026 Daniel Boehringer under the MIT licence (see LICENSE).
//  created by daniel boehringer on 29/DEC/2023
//  2026: card rendering for Aristo3 (Switched-On Bach II): rows run top to bottom,
//        jacks sit on the card edge and are coloured by signal, activity light
//  cappuccino port of
//  EFView.m
//  EFLaceView
//
//  Created by MacBook Pro ef on 25/07/06.
//  Copyright 2006 Edouard FISCHER. All rights reserved.
//  Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:
//
//    -    Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
//    -    Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
//    -    Neither the name of Edouard FISCHER nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

//  THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.


var _inoutputObservationContext = 1094;

// --------------------------------------------------------------------------------
// Geometry and style of a module card
// --------------------------------------------------------------------------------

var EFCardInset      = 7.0,     // room for the shadow and for jacks that sit on the edge
    EFCardRadius     = 10.0,
    EFHeaderHeight   = 40.0,
    EFRowHeight      = 21.0,
    EFJackRadius     = 5.5,
    EFJackHitWidth   = 20.0,
    EFMinimumWidth   = 142.0;

var EFTitleFont     = nil,
    EFSubtitleFont  = nil,
    EFLabelFont     = nil;

// KVO change values can be nil, CPNull, an array or a set
function EFObjectsOf(aValue)
{
    if (!aValue || aValue === [CPNull null] || ![aValue respondsToSelector:@selector(allObjects)])
        return [];

    return [aValue allObjects];
}

function EFAttributes(aFont, aColor)
{
    return [CPDictionary dictionaryWithObjects:[aFont, aColor] forKeys:[CPFontAttributeName, CPForegroundColorAttributeName]];
}

function EFFonts()
{
    if (!EFTitleFont)
    {
        EFTitleFont = [CPFont boldSystemFontOfSize:12.5];
        EFSubtitleFont = [CPFont systemFontOfSize:10.5];
        EFLabelFont = [CPFont systemFontOfSize:11.0];
    }
}

@implementation CPString(SizingAddition)
- (CPSize)sizeWithAttributes:(CPDictionary)stringAttributes
{
    return [self sizeWithFont:[stringAttributes objectForKey:CPFontAttributeName] inWidth:NULL];
}
- (void)drawAtPoint:(CGPoint)aPoint withAttributes:attributes
{
    var ctx = [[CPGraphicsContext currentContext] graphicsPort];

    if ([attributes objectForKey:CPFontAttributeName])
        CGContextSelectFont(ctx, [attributes objectForKey:CPFontAttributeName]);

    if ([attributes objectForKey:CPForegroundColorAttributeName])
        CGContextSetFillColor(ctx, [attributes objectForKey:CPForegroundColorAttributeName]);

    CGContextShowTextAtPoint(ctx, aPoint.x, aPoint.y, self);
}
@end

@implementation CPGraphicsContext(MonkeyAddition)
+ (BOOL)currentContextDrawingToScreen
{
    return YES;
}
@end

@implementation CPColor(SomeAdditions)
+ (CPColor)controlBackgroundColor
{
    return [CPColor whiteColor];
}

+ (CPColor)controlShadowColor
{
    return [CPColor colorWithWhite:0.0 alpha:0.14];
}

// Aristo3 accent blue
+ (CPColor)selectedControlColor
{
    return [CPColor colorWithHexString:@"1780FB"];
}
@end

@implementation CPBezierPath(RoundedRectangle)

+ (CPBezierPath)bezierPathWithRoundedRect:(CPRect)aRect radius:(float)radius
{
    return [self bezierPathWithRoundedRect:aRect xRadius:radius yRadius:radius];
}

@end

@class CPTrackingArea;

@implementation EFView : CPView
{
    CPString                _title;
    CPString                _subtitle;
    CPColor                 _titleColor;
    CPMutableSet            _inputs;
    CPMutableSet            _outputs;
    float                   _verticalOffset;
    CPMutableDictionary     _stringAttributes;
    id                      _data @accessors(property=data);
    CGPoint                 _lastMouseLoc;
    CPTrackingArea          _trackingArea;
    id                      _hoveredHole;
    float                   _activity;
}

- (id)init
{
    return [self initWithFrame:CGRectMake (0,0,10,10)];
}

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];

    if (self)
    {
        EFFonts();

        _inputs = [[CPMutableSet alloc] init];
        _outputs = [[CPMutableSet alloc] init];

        _stringAttributes = [[CPMutableDictionary alloc] init];
        [_stringAttributes setObject:EFLabelFont forKey:CPFontAttributeName];
        [_stringAttributes setObject:[CPColor colorWithWhite:0.0 alpha:0.78] forKey:CPForegroundColorAttributeName];

        _title = @"Title bar";
        _titleColor = [CPColor grayColor];
        _verticalOffset = 0;
        _activity = 0;

        [self setFrameSize:[self minimalSize]];
        [self setNeedsDisplay:YES];

        // need to update view when labels or positions are changed in inputs or ouputs
        [self addObserver:self forKeyPath:@"inputs" options:(CPKeyValueObservingOptionNew|CPKeyValueObservingOptionOld) context:_inoutputObservationContext];
        [self addObserver:self forKeyPath:@"outputs" options:(CPKeyValueObservingOptionNew|CPKeyValueObservingOptionOld) context:_inoutputObservationContext];

        _trackingArea = [[CPTrackingArea alloc] initWithRect:CGRectMakeZero()
                                                    options:CPTrackingMouseMoved | CPTrackingMouseEnteredAndExited | CPTrackingActiveInKeyWindow | CPTrackingInVisibleRect
                                                      owner:self
                                                   userInfo:nil];
        [self addTrackingArea:_trackingArea];
    }

    return self;
}

- (void)removeFromSuperview
{
    [self removeTrackingArea:_trackingArea];

    var holes = [[_inputs allObjects] arrayByAddingObjectsFromArray:[_outputs allObjects]];

    for (var i = 0; i < [holes count]; i++)
    {
        [holes[i] removeObserver:self forKeyPath:@"label"];
        [holes[i] removeObserver:self forKeyPath:@"position"];
        [holes[i] removeObserver:self forKeyPath:@"laces"];
    }

    [super removeFromSuperview];
}

#pragma mark -
#pragma mark *** setters and accessors ***

- (float)verticalOffset
{
    return _verticalOffset;
}

- (void)setVerticalOffset:(float)aValue
{
    _verticalOffset = MAX(aValue, 0);
    [self setHeight:MAX([self minimalSize].height, [self height])];
    [[self superview] setNeedsDisplay:YES];
}

- (BOOL)isSelected
{
    return [[[self superview] selectedSubViews] containsObject:self];
}

- (CPColor)titleColor
{
    return _titleColor;
}

- (void)setTitleColor:(CPColor)aColor
{
    if (aColor && aColor != _titleColor)
        _titleColor = aColor;

    [self setNeedsDisplay:YES];
}

- (CPString)title
{
    return (_title == nil) ? @"" : _title;
}

- (void)setTitle:(CPString)aTitle
{
    if (aTitle != _title)
    {
        _title = aTitle;
        [self setWidth:MAX([self minimalSize].width, [self width])];
        [self setNeedsDisplay:YES];
    }
}

- (CPString)subtitle
{
    return (_subtitle == nil) ? @"" : _subtitle;
}

- (void)setSubtitle:(CPString)aSubtitle
{
    if (aSubtitle != _subtitle)
    {
        _subtitle = aSubtitle;
        [self setWidth:MAX([self minimalSize].width, [self width])];
        [self setNeedsDisplay:YES];
    }
}

// 0..1, drives the activity light in the header
- (void)setActivity:(float)aValue
{
    aValue = Math.round(aValue * 20) / 20;

    if (aValue != _activity)
    {
        _activity = aValue;
        [self setNeedsDisplay:YES];
    }
}

- (float)originX
{
    return [self frame].origin.x;
}

- (float)originY
{
    return [self frame].origin.y;
}

- (float)width
{
    return [self frame].size.width;
}

- (float)height
{
    return [self frame].size.height;
}

- (void)setOriginX:(float)aFloat
{
    if (aFloat != [self originX])
    {
        var frame = [self frame];
        frame.origin.x = aFloat;
        [self setFrame:frame];
        [[self superview] setNeedsDisplay:YES];
    }
}

- (void)setOriginY:(float)aFloat
{
    if (aFloat != [self originY])
    {
        var frame = [self frame];
        frame.origin.y = aFloat;
        [self setFrame:frame];
        [[self superview] setNeedsDisplay:YES];
    }
}

- (void)setWidth:(float)aFloat
{
    if (aFloat != [self width])
    {
        var frame = [self frame];
        frame.size.width = MAX(aFloat, [self minimalSize].width);
        [self setFrame:frame];
        [[self superview] setNeedsDisplay:YES];
    }
}

- (void)setHeight:(float)aFloat
{
    if (aFloat != [self height])
    {
        var frame = [self frame];
        frame.size.height = MAX(aFloat, [self minimalSize].height);
        [self setFrame:frame];
        [[self superview] setNeedsDisplay:YES];
    }
}

- (CPMutableSet)inputs
{
    return _inputs;
}

- (void)setInputs:(CPMutableSet)aSet
{
    if (aSet != _inputs)
        _inputs = aSet;
}

- (CPArray)orderedInputs
{
    return [self orderedHoles:[self inputs]];
}

- (CPArray)orderedHoles:(CPSet)aSet
{
    var sort = [[CPSortDescriptor alloc] initWithKey:@"position" ascending:YES];

    return [[aSet allObjects] sortedArrayUsingDescriptors:[CPArray arrayWithObject:sort]];
}

- (CPMutableSet)outputs
{
    return _outputs;
}

- (void)setOutputs:(CPMutableSet)aSet
{
    if (aSet != _outputs)
        _outputs = aSet;
}

- (CPArray)orderedOutputs
{
    return [self orderedHoles:[self outputs]];
}

#pragma mark -
#pragma mark *** jacks ***

// rows run top to bottom below the header
- (float)_centerYOfRow:(int)aRow
{
    return EFCardInset + EFHeaderHeight + _verticalOffset + EFRowHeight * aRow + EFRowHeight / 2.0;
}

- (int)_rowAtY:(float)y
{
    var row = Math.floor((y - EFCardInset - EFHeaderHeight - _verticalOffset) / EFRowHeight);
    return row;
}

- (id)endHole:(CGPoint)aPoint
{
    var mousePos = [self convertPoint:aPoint fromView:[self superview]];

    if (mousePos.x >= 0 && mousePos.x < EFJackHitWidth)
    {
        var row = [self _rowAtY:mousePos.y],
            holes = [self orderedInputs],
            res = (row >= 0 && row < [holes count]) ? holes[row] : nil;

        if (res)
            [res setValue:_data forKey:@"data"];

        return res;
    }

    return nil;
}

- (id)startHole:(CGPoint)aPoint
{
    var mousePos = [self convertPoint:aPoint fromView:[self superview]],
        width = [self bounds].size.width;

    if (mousePos.x > width - EFJackHitWidth && mousePos.x <= width)
    {
        var row = [self _rowAtY:mousePos.y],
            holes = [self orderedOutputs],
            res = (row >= 0 && row < [holes count]) ? holes[row] : nil;

        if (res)
            [res setValue:_data forKey:@"data"];

        return res;
    }

    return nil;
}

- (CGPoint)endHolePoint:(id)aEndHole
{
    var row = [[self orderedInputs] indexOfObject:aEndHole];

    return [self convertPoint:CGPointMake(EFCardInset, [self _centerYOfRow:row]) toView:[self superview]];
}

- (CGPoint)startHolePoint:(id)aStartHole
{
    var row = [[self orderedOutputs] indexOfObject:aStartHole];

    return [self convertPoint:CGPointMake([self bounds].size.width - EFCardInset, [self _centerYOfRow:row]) toView:[self superview]];
}

- (CPSize)minimalSize
{
    EFFonts();

    var titleWidth = [[self title] sizeWithFont:EFTitleFont].width,
        subtitleWidth = [[self subtitle] sizeWithFont:EFSubtitleFont].width,
        maxInputWidth = 0,
        maxOutputWidth = 0,
        inputs = [self orderedInputs],
        outputs = [self orderedOutputs];

    for (var i = 0; i < [inputs count]; i++)
        maxInputWidth = MAX(maxInputWidth, [[inputs[i] valueForKey:@"label"] sizeWithFont:EFLabelFont].width);

    for (var j = 0; j < [outputs count]; j++)
        maxOutputWidth = MAX(maxOutputWidth, [[outputs[j] valueForKey:@"label"] sizeWithFont:EFLabelFont].width);

    var jackSpace = 2 * (EFCardInset + EFJackRadius + 8),
        rows = MAX(1, MAX([inputs count], [outputs count])),
        width = MAX(EFMinimumWidth, MAX(titleWidth, subtitleWidth) + 2 * EFCardInset + 40, maxInputWidth + maxOutputWidth + jackSpace + 16);

    return CGSizeMake(Math.ceil(width), EFCardInset * 2 + EFHeaderHeight + _verticalOffset + rows * EFRowHeight + 8);
}

#pragma mark -
#pragma mark *** drawing ***

- (void)_drawJackAt:(CGPoint)aPoint signal:(CPString)aSignal hovered:(BOOL)isHovered connected:(BOOL)isConnected
{
    var color = [[self superview] respondsToSelector:@selector(colorForSignal:)] ? [[self superview] colorForSignal:aSignal] : [CPColor grayColor],
        r = EFJackRadius + (isHovered ? 1.5 : 0),
        path = [CPBezierPath bezierPathWithOvalInRect:CGRectMake(aPoint.x - r, aPoint.y - r, 2 * r, 2 * r)];

    // socket
    [[CPColor whiteColor] setFill];
    [path fill];
    [color setStroke];
    [path setLineWidth:2.0];
    [path stroke];

    // a plugged socket is filled
    var inner = r - (isConnected ? 2.2 : 3.2),
        dot = [CPBezierPath bezierPathWithOvalInRect:CGRectMake(aPoint.x - inner, aPoint.y - inner, 2 * inner, 2 * inner)];

    [(isConnected ? color : [color colorWithAlphaComponent:0.25]) setFill];
    [dot fill];
}

- (void)drawRect:(CGRect)rect
{
    var ctx = [[CPGraphicsContext currentContext] graphicsPort],
        bounds = [self bounds],
        card = CGRectInset(bounds, EFCardInset, EFCardInset),
        selected = [self isSelected],
        accent = _titleColor || [CPColor grayColor],
        laceView = [self superview],
        shape = [CPBezierPath bezierPathWithRoundedRect:card radius:EFCardRadius];

    // card with a soft shadow
    CGContextSaveGState(ctx);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, selected ? 3 : 1.5), selected ? 9 : 5, [CPColor colorWithWhite:0.0 alpha:selected ? 0.22 : 0.13]);
    [[CPColor whiteColor] setFill];
    [shape fill];
    CGContextRestoreGState(ctx);

    // header: a light wash of the module colour and a solid accent bar
    CGContextSaveGState(ctx);
    [shape addClip];
    [[accent colorWithAlphaComponent:0.09] setFill];
    [CPBezierPath fillRect:CGRectMake(card.origin.x, card.origin.y, card.size.width, EFHeaderHeight)];
    [accent setFill];
    [CPBezierPath fillRect:CGRectMake(card.origin.x, card.origin.y, card.size.width, 3.5)];
    [[CPColor colorWithWhite:0.0 alpha:0.07] setFill];
    [CPBezierPath fillRect:CGRectMake(card.origin.x, card.origin.y + EFHeaderHeight, card.size.width, 1)];
    CGContextRestoreGState(ctx);

    // title and subtitle
    var textX = card.origin.x + 12;
    [[self title] drawAtPoint:CGPointMake(textX, card.origin.y + 17)
               withAttributes:EFAttributes(EFTitleFont, [CPColor colorWithWhite:0.0 alpha:0.86])];
    [[self subtitle] drawAtPoint:CGPointMake(textX, card.origin.y + 31)
                  withAttributes:EFAttributes(EFSubtitleFont, accent)];

    // activity light
    var ledX = CGRectGetMaxX(card) - 16,
        ledY = card.origin.y + 21,
        led = [CPBezierPath bezierPathWithOvalInRect:CGRectMake(ledX - 3.5, ledY - 3.5, 7, 7)];

    [[CPColor colorWithWhite:0.0 alpha:0.10] setFill];
    [led fill];

    if (_activity > 0)
    {
        CGContextSaveGState(ctx);
        CGContextSetShadowWithColor(ctx, CGSizeMake(0, 0), 6 * _activity, accent);
        [[accent colorWithAlphaComponent:0.25 + 0.75 * _activity] setFill];
        [led fill];
        CGContextRestoreGState(ctx);
    }

    // outline
    [shape setLineWidth:selected ? 2.0 : 1.0];
    [(selected ? [CPColor selectedControlColor] : [CPColor colorWithWhite:0.0 alpha:0.14]) setStroke];
    [shape stroke];

    // inputs: jack on the left edge, label to its right
    var inputs = [self orderedInputs];

    for (var i = 0; i < [inputs count]; i++)
    {
        var hole = inputs[i],
            y = [self _centerYOfRow:i],
            connected = [laceView respondsToSelector:@selector(isHoleConnected:)] && [laceView isHoleConnected:hole];

        [self _drawJackAt:CGPointMake(EFCardInset, y) signal:[hole valueForKey:@"signal"] hovered:(hole === _hoveredHole) connected:connected];
        [[hole valueForKey:@"label"] drawAtPoint:CGPointMake(EFCardInset + EFJackRadius + 8, y) withAttributes:_stringAttributes];
    }

    // outputs: jack on the right edge, label right-aligned before it
    var outputs = [self orderedOutputs];

    for (var j = 0; j < [outputs count]; j++)
    {
        var hole = outputs[j],
            y = [self _centerYOfRow:j],
            label = [hole valueForKey:@"label"],
            labelWidth = [label sizeWithFont:EFLabelFont].width,
            x = bounds.size.width - EFCardInset,
            connected = [[hole valueForKey:@"laces"] count] > 0;

        [self _drawJackAt:CGPointMake(x, y) signal:[hole valueForKey:@"signal"] hovered:(hole === _hoveredHole) connected:connected];
        [label drawAtPoint:CGPointMake(x - EFJackRadius - 8 - labelWidth, y) withAttributes:_stringAttributes];
    }
}

-(void)setFrame:(CGRect)aRect
{
    var orFrame = [self frame];

    if (orFrame.origin.x != aRect.origin.x)
    {
        [self willChangeValueForKey:@"originX"];
        [self willChangeValueForKey:@"drawingBounds"];
    }

    if (orFrame.origin.y != aRect.origin.y)
    {
        [self willChangeValueForKey:@"originY"];
        [self willChangeValueForKey:@"drawingBounds"];
    }

    if (orFrame.size.height != aRect.size.height)
    {
        [self willChangeValueForKey:@"height"];
        [self willChangeValueForKey:@"drawingBounds"];
    }

    if (orFrame.size.width != aRect.size.width)
    {
        [self willChangeValueForKey:@"width"];
        [self willChangeValueForKey:@"drawingBounds"];
    }

    [super setFrame:aRect];

    if (orFrame.origin.x != aRect.origin.x)
    {
        [self didChangeValueForKey:@"originX"];
        [self didChangeValueForKey:@"drawingBounds"];
    }

    if (orFrame.origin.y != aRect.origin.y)
    {
        [self didChangeValueForKey:@"originY"];
        [self didChangeValueForKey:@"drawingBounds"];
    }

    if (orFrame.size.height != aRect.size.height)
    {
        [self didChangeValueForKey:@"height"];
        [self didChangeValueForKey:@"drawingBounds"];
    }

    if (orFrame.size.width != aRect.size.width)
    {
        [self didChangeValueForKey:@"width"];
        [self didChangeValueForKey:@"drawingBounds"];
    }
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (CPView)hitTest:(CGPoint)aPoint
{
    return (([self startHole:aPoint] != nil) || ([self endHole:aPoint] != nil)) ? nil : [super hitTest:aPoint];
}

- (void)_dragWithEvent:(CPEvent)theEvent
{
    var sView = [self superview];
    var mouseLoc;

    switch ([theEvent type])
    {
        case CPLeftMouseDragged:
        {
            [[CPCursor closedHandCursor] set];
            mouseLoc = [sView convertPoint:[theEvent locationInWindow] fromView:nil];

            var selected = [sView selectedSubViews],
                dx = mouseLoc.x - _lastMouseLoc.x,
                dy = mouseLoc.y - _lastMouseLoc.y,
                limits = [sView bounds];

            // keep every selected card inside the patchbay
            for (var i = 0; i < [selected count]; i++)
            {
                var f = [selected[i] frame];
                dx = MAX(dx, -f.origin.x);
                dy = MAX(dy, -f.origin.y);
                dx = MIN(dx, CGRectGetMaxX(limits) - CGRectGetMaxX(f));
                dy = MIN(dy, CGRectGetMaxY(limits) - CGRectGetMaxY(f));
            }

            for (var i = 0; i < [selected count]; i++)
                [selected[i] setFrame:CGRectOffset([selected[i] frame], dx, dy)];

            _lastMouseLoc = CGPointMake(_lastMouseLoc.x + dx, _lastMouseLoc.y + dy);
            [self autoscroll:theEvent];
            [sView setNeedsDisplay:YES];
            [CPApp setTarget:self selector:@selector(_dragWithEvent:) forNextEventMatchingMask:CPLeftMouseDraggedMask | CPLeftMouseUpMask untilDate:nil inMode:nil dequeue:YES];

            break;
        }
        case CPLeftMouseUp:
            [[CPCursor arrowCursor] set];
            [sView setNeedsDisplay:YES];
            break;
    }
}

- (void)mouseMoved:(CPEvent)theEvent
{
    var aPoint = [[self superview] convertPoint:[theEvent locationInWindow] fromView:nil],
        hole = [self startHole:aPoint] || [self endHole:aPoint];

    if (hole !== _hoveredHole)
    {
        _hoveredHole = hole;
        [self setNeedsDisplay:YES];

        if (hole)
            [[CPCursor pointingHandCursor] set];
        else
            [[CPCursor arrowCursor] set];
    }

    if (!hole)
        return;

    var delegate = [[self superview] delegate];

    if (delegate && [delegate respondsToSelector:@selector(laceView:showTooltipForHole:)])
        [delegate laceView:[self superview] showTooltipForHole:hole];
}

- (void)mouseExited:(CPEvent)theEvent
{
    if (_hoveredHole)
    {
        _hoveredHole = nil;
        [self setNeedsDisplay:YES];
        [[CPCursor arrowCursor] set];
    }
}

- (void)mouseDown:(CPEvent)theEvent
{
    var sView = [self superview];

    if ([theEvent modifierFlags] & CPShiftKeyMask)
    {
        // add to selection
        [sView selectView:self state:YES];
    }
    else if ([theEvent modifierFlags] & CPCommandKeyMask)
    {
        // inverse selection
        [sView selectView:self state:![self isSelected]];
    }
    else if (![self isSelected])
    {
        [sView deselectViews];
        [sView selectView:self state:YES];
    }

    [[self window] makeFirstResponder:sView];
    _lastMouseLoc = [sView convertPoint:[theEvent locationInWindow] fromView:nil];

    [CPApp setTarget:self selector:@selector(_dragWithEvent:) forNextEventMatchingMask:CPLeftMouseDraggedMask | CPLeftMouseUpMask untilDate:nil inMode:nil dequeue:YES];
}

- (void)observeValueForKeyPath:(CPString)keyPath ofObject:(id)object change:(CPDictionary)change context:(id)context
{
    if (((keyPath == @"inputs") || keyPath == @"outputs") && (context == _inoutputObservationContext))
    {
        var newV = [CPSet setWithArray:EFObjectsOf([change valueForKey:@"new"])],
            old = [CPSet setWithArray:EFObjectsOf([change valueForKey:@"old"])];

        var inserted = [newV mutableCopy];
        [inserted minusSet:old];

        var removed = [old mutableCopy];
        [removed minusSet:newV];

        var insertedObjects = [inserted allObjects];

        for (var i = 0; i < [insertedObjects count]; i++)
        {
            var anObject = insertedObjects[i];
            [anObject addObserver:self forKeyPath:@"label" options:0 context:_inoutputObservationContext];
            [anObject addObserver:self forKeyPath:@"position" options:0 context:_inoutputObservationContext];
            [anObject addObserver:self forKeyPath:@"laces" options:0 context:_inoutputObservationContext];
        }

        var removedObjects = [removed allObjects];

        for (var i = 0; i < [removedObjects count]; i++)
        {
            var anObject = removedObjects[i];
            [anObject removeObserver:self forKeyPath:@"label"];
            [anObject removeObserver:self forKeyPath:@"position"];
            [anObject removeObserver:self forKeyPath:@"laces"];
        }

        [self setWidth:MAX([self minimalSize].width, [self width])];
        [self setHeight:MAX([self minimalSize].height, [self height])];
        [[self superview] setNeedsDisplay:YES];
    }

    if ((keyPath == @"label") && (context == _inoutputObservationContext))
    {
        [self setWidth:MAX([self minimalSize].width, [self width])];
        [self setHeight:MAX([self minimalSize].height, [self height])];
    }

    if ((keyPath == @"position") && (context == _inoutputObservationContext))
        [[self superview] setNeedsDisplay:YES];

    if ([keyPath isEqualToString:@"laces"])
    {
        [self setNeedsDisplay:YES];
        [[self superview] setNeedsDisplay:YES];
    }
}
@end
