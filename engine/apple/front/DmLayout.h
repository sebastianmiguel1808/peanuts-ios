// Where the iOS front end puts the game's picture and the touch controls (front_ios.m lays the views out, DmGamepad.m its controls): pure functions of the view's bounds,
// its safe area and an iPhone Duo's fold (UIKit's division region, which includes its interactive margins), so the Duo harness tests them without a device (dm/ios/tests/duo).
#pragma once
#include <stdbool.h>
#include <stdint.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct { CGRect game, controls; BOOL separated, topSafeOnly, customPicture; } DmLayout;

// Rotation (DM_ROTATION, a launcher and in-game menu setting): auto, landscape or portrait. auto gives `automatic`: every orientation for the view controllers, so the app's own list
// decides, and for the app (front_ios_app_orientations) its Info.plist list for the device: the phone's two landscapes, the iPad's four. landscape locks the two landscapes, portrait
// upright (upside down too where the device has it: an iPad, not a Face ID iPhone)
static inline UIInterfaceOrientationMask dm_rotation_mask(const char *_Nullable value, UIInterfaceOrientationMask automatic) {
    if (value && !strcmp(value, "landscape")) return UIInterfaceOrientationMaskLandscape;
    if (value && !strcmp(value, "portrait")) return UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskPortraitUpsideDown;
    return automatic;
}

static inline UIEdgeInsets dm_game_safe_insets(CGRect bounds, UIEdgeInsets insets, BOOL duo) {
    // A non-finite inset (a corrupt safe area) must not reach UIEdgeInsetsInsetRect: it poisons every rect below
    if (!isfinite(insets.top)) insets.top = 0;
    if (!isfinite(insets.left)) insets.left = 0;
    if (!isfinite(insets.bottom)) insets.bottom = 0;
    if (!isfinite(insets.right)) insets.right = 0;
    return duo && isfinite(bounds.size.height) && isfinite(bounds.size.width) && bounds.size.height > bounds.size.width ? UIEdgeInsetsMake(insets.top, 0, 0, 0) : insets;
}

// The picture's width / height before the game's first present (front.h front_picture_shape gives the layer's shape when a game sizes its vi layer)
#define DM_PICTURE_16_9 (16.0 / 9.0)

// The largest centered rectangle of the picture's shape (aspect = width / height) in b
static inline CGRect dm_aspect_fit(CGRect b, CGFloat aspect) {
    CGFloat w = b.size.width, h = b.size.height;
    if (!isfinite(w) || !isfinite(h) || !isfinite(b.origin.x) || !isfinite(b.origin.y) || !isfinite(aspect) || w <= 0 || h <= 0 || aspect <= 0) return CGRectZero;
    if (w / h > aspect) w = h * aspect; else h = w / aspect;
    w = floor(w); h = floor(h); if (w < 1 || h < 1) return CGRectZero;
    return CGRectMake(floor(CGRectGetMidX(b) - w / 2), floor(CGRectGetMidY(b) - h / 2), w, h);
}

static inline CGRect dm_horizontal_division(CGRect b, CGRect division) {
    if (CGRectIsNull(division) || !isfinite(division.origin.x) || !isfinite(division.origin.y) ||
        !isfinite(division.size.width) || !isfinite(division.size.height) ||
        !isfinite(b.origin.x) || !isfinite(b.origin.y) || !isfinite(b.size.width) || !isfinite(b.size.height) ||
        division.size.width <= division.size.height) return CGRectNull;
    // Preserve zero-height inactive folds and clip regions during display handoff.
    CGFloat x = MAX(CGRectGetMinX(b), CGRectGetMinX(division));
    CGFloat y = MAX(CGRectGetMinY(b), CGRectGetMinY(division));
    CGFloat right = MIN(CGRectGetMaxX(b), CGRectGetMaxX(division));
    CGFloat bottom = MIN(CGRectGetMaxY(b), CGRectGetMaxY(division));
    if (right - x < b.size.width * 0.9 || bottom < y ||
        y <= CGRectGetMinY(b) || bottom >= CGRectGetMaxY(b)) return CGRectNull;
    return CGRectMake(x, y, right - x, bottom - y);
}

static inline DmLayout dm_layout(CGRect b, UIEdgeInsets insets, BOOL partiallyOpen, CGRect division, CGFloat aspect) {
    DmLayout l = { dm_aspect_fit(b, aspect), b, NO, NO, NO };
    if (CGRectIsEmpty(b) || !isfinite(b.origin.x) || !isfinite(b.origin.y) || !isfinite(b.size.width) || !isfinite(b.size.height)) return l;
    division = dm_horizontal_division(b, division);
    BOOL portrait = b.size.height > b.size.width;
    if (!portrait && (!partiallyOpen || CGRectIsNull(division))) return l;
    if (CGRectIsNull(division)) division = CGRectMake(b.origin.x, CGRectGetMidY(b), b.size.width, 0);
    insets = dm_game_safe_insets(b, insets, NO);
    CGRect safe = UIEdgeInsetsInsetRect(b, insets);
    CGRect upper = CGRectMake(CGRectGetMinX(safe), CGRectGetMinY(safe), safe.size.width,
                             CGRectGetMinY(division) - CGRectGetMinY(safe));
    CGRect lower = CGRectMake(CGRectGetMinX(b), CGRectGetMaxY(division), b.size.width,
                             CGRectGetMaxY(b) - CGRectGetMaxY(division));
    if (upper.size.width <= 0 || upper.size.height <= 0 || lower.size.height < 0 || CGRectGetMaxY(safe) <= CGRectGetMinY(lower)) return l;
    l.game = dm_aspect_fit(upper, aspect); l.controls = lower; l.separated = YES;
    return l;
}

// The picture is on a TV (front_ios.m DmTVSceneDelegate): the controls take the whole view and no touch goes to the game's touch screen (the game is docked there).
static inline DmLayout dm_layout_pad_only(CGRect b) { return (DmLayout){ CGRectZero, b, NO, NO, NO }; }

// Custom landscape viewport (DM_VIEWPORT_CUSTOM): scales the fitted landscape picture to 60–100% and moves it within b by signed
// fractions of the available travel on each axis (-1 left/top, 0 center, 1 right/bottom), keeping its aspect ratio and the overlay controls in place.
// Portrait, tabletop/fold splits and TV pad-only layouts stay fitted.
static inline DmLayout dm_layout_custom_picture(DmLayout l, CGRect b, CGFloat scale, CGFloat x, CGFloat y) {
    if (l.separated || !isfinite(b.origin.x) || !isfinite(b.origin.y) || !isfinite(b.size.width) || !isfinite(b.size.height) ||
        !isfinite(l.game.origin.x) || !isfinite(l.game.origin.y) || !isfinite(l.game.size.width) || !isfinite(l.game.size.height) ||
        b.size.width <= b.size.height || CGRectIsEmpty(l.game) || CGRectGetMinX(l.game) < CGRectGetMinX(b) || CGRectGetMinY(l.game) < CGRectGetMinY(b) || CGRectGetMaxX(l.game) > CGRectGetMaxX(b) || CGRectGetMaxY(l.game) > CGRectGetMaxY(b)) return l;
    scale = isfinite(scale) ? fmin(fmax(scale, 0.6), 1) : 1;
    x = isfinite(x) ? fmin(fmax(x, -1), 1) : 0;
    y = isfinite(y) ? fmin(fmax(y, -1), 1) : 0;
    CGFloat w = l.game.size.width * scale, h = l.game.size.height * scale;
    CGFloat left = CGRectGetMinX(b), top = CGRectGetMinY(b);
    CGFloat freeX = fmax(b.size.width - w, 0), freeY = fmax(b.size.height - h, 0);
    l.game = CGRectMake(left + freeX * (1 + x) / 2, top + freeY * (1 + y) / 2, w, h);
    l.customPicture = YES;
    return l;
}

// Whether a touch at p can begin a game touch-screen contact: separated and custom-viewport layouts restrict starts to the picture rectangle
// so touches in the surrounding control margin do not send clamped edge touches to the game.
static inline BOOL dm_game_touch_begins(DmLayout l, CGPoint p) {
    return !CGRectIsEmpty(l.game) && (!(l.separated || l.customPicture) || CGRectContainsPoint(l.game, p));
}

// Whether a touch that landed beside the picture and is now at p has slid onto it
static inline BOOL dm_game_touch_enters(DmLayout l, CGPoint p) { return !CGRectIsEmpty(l.game) && CGRectContainsPoint(l.game, p); }

// A point in the view as the game's touch screen sees it: normalized on the game rectangle. Clamped to [0, 0.999].
static inline CGPoint dm_game_touch_point(CGRect game, CGPoint p) {
    CGFloat w = game.size.width, h = game.size.height;
    if (!isfinite(w) || !isfinite(h) || !isfinite(game.origin.x) || !isfinite(game.origin.y) || !isfinite(p.x) || !isfinite(p.y) || w <= 0 || h <= 0) return CGPointZero;
    return CGPointMake(fmin(fmax((p.x - CGRectGetMinX(game)) / w, 0), 0.999), fmin(fmax((p.y - CGRectGetMinY(game)) / h, 0), 0.999));
}

UIView *dm_gamepad_view(CGRect frame);
void dm_gamepad_arrange(UIView *view, DmLayout layout);
void dm_gamepad_reset(void);
void dm_gamepad_opmode_changed(void);   // the console mode changed (the in-game menu, a TV): the Tap layout exists only in handheld mode
// The saved touch layout drawn by the Swift app over the game
// (ControlesTactiles.swift): while active, DmGamepad's fixed pad
// and gear hide and unclaimed touches go to the game's touch
// screen; dm_touch_ext_set is that overlay's input source in
// DmGamepad.m's publish() (dm_input_set has one slot, shared
// with the keyboard and shake), buttons in dm_input.h bits,
// sticks ±32767, up positive. dm_gamepad_reset also clears it.
void dm_touch_ext_active(bool on);
void dm_touch_ext_set(uint64_t buttons, int32_t lx, int32_t ly, int32_t rx, int32_t ry);
bool dm_touch_ext_pad_connected(void);   // a physical controller is connected (the overlay hides, as the fixed pad does)

NS_ASSUME_NONNULL_END
