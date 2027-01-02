#include "../tweak/CameraBarLayout.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    AGCameraRect row = AGCameraShutterBounds((AGCameraRect){34,658,325,80},393);
    assert(row.width == 80 && row.x == 156.5);
    assert(AGCameraBarLayout(393,852,34,row,609).dial.width == 393);
    assert(AGCameraShutterBounds((AGCameraRect){0,658,393,80},393).width == 393);
    AGCameraRect s = {161, 680, 71, 71};
    AGCameraLayout a = AGCameraBarLayout(393, 852, 34, s, 631);
    assert(a.dial.width == 393 && a.coveredSwitch.y > 751);
    assert(a.dial.y > 631 && a.dial.y + a.dial.height < s.y);
    assert(AGCameraZoomReference(666, s) == 632);
    assert(AGCameraZoomReference(590, s) == 590);
    assert(AGCameraZoomReference(999, s) == 999);
    assert(isnan(AGCameraZoomReference(NAN, s)));
    AGCameraRect t = {24, 763, 44, 44};
    AGCameraCorners c = AGCameraCornerLayout(a, s, t, 393, 852, 34);
    assert(c.thumbnail.width && c.thumbnail.y == c.flip.y);
    assert(c.thumbnail.x + c.thumbnail.width < s.x && c.flip.x > s.x + s.width);
    assert(c.coveredRow.y > s.y + s.height && c.coveredRow.y <= t.y);
    t.x = 150;
    assert(!AGCameraCornerLayout(a, s, t, 393, 852, 34).thumbnail.width);
    t.x = 24;
    t.y = 680;
    assert(!AGCameraCornerLayout(a, s, t, 393, 852, 34).thumbnail.width);
    t.y = NAN;
    assert(!AGCameraCornerLayout(a, s, t, 393, 852, 34).thumbnail.width);
    t.y = 763;
    a = AGCameraBarLayout(393, 852, 34, s, 650);
    assert(!AGCameraCornerLayout(a, s, t, 393, 852, 34).thumbnail.width);
    assert(a.dial.x >= 70 && a.dial.y >= 754 && a.coveredSwitch.width == 0);
    assert(!AGCameraBarLayout(852, 393, 0, s, 0).dial.width);
    assert(!AGCameraBarLayout(393, 852, 34, s, NAN).dial.width);
    assert(!AGCameraBarLayout(393, 852, 34, s, -1).dial.width);
    assert(!AGCameraBarLayout(393, 852, 34, s, 777).dial.width);
    assert(!AGCameraBarLayout(393, 852, INFINITY, s, 0).dial.width);
    assert(!AGCameraBarLayout(393, 852, 34, (AGCameraRect){0}, 0).dial.width);
    a = AGCameraBarLayout(393, 852, 34, s, 0);
    assert(a.dial.y > s.y + s.height && !a.coveredSwitch.width);
    s.y = 720;
    assert(!AGCameraBarLayout(393, 852, 34, s, 0).dial.width);
    s.y = 680;
    s.x = 80;
    assert(!AGCameraBarLayout(393, 852, 34, s, 0).dial.width);
    for (int w = 360; w <= 460; ++w) {
        int h = (int)(w * 2.16);
        for (int y = h - 230; y < h; ++y) {
            s = (AGCameraRect){w / 2.0 - 36, y, 72, 72};
            for (int z = y - 70; z <= y + 94; ++z) {
                a = AGCameraBarLayout(w, h, 34, s, z);
                AGCameraRect d = a.dial;
                if (!d.width) continue;
                assert(d.y + d.height <= h - 34 && d.height >= 44);
                assert(d.y > z && (d.y + d.height < y || d.y > y + 72));
                AGCameraRect low = a.coveredSwitch.width ? a.coveredSwitch : d;
                assert(low.x >= 68 && low.x + low.width <= w - 68);
                assert(low.y > y + 72 && low.y + low.height <= h - 34);
                if (z == y - 70) {
                    t = (AGCameraRect){20, h - 85, 44, 44};
                    c = AGCameraCornerLayout(a, s, t, w, h, 34);
                    if (!c.thumbnail.width) continue;
                    assert(c.thumbnail.y > d.y + d.height);
                    assert(c.thumbnail.x + c.thumbnail.width < s.x);
                    assert(c.flip.x > s.x + s.width);
                    assert(c.flip.y + c.flip.height < c.coveredRow.y);
                    assert(c.coveredRow.y > y + 72);
                }
            }
        }
    }
    puts("Camera bar geometry passed");
}
