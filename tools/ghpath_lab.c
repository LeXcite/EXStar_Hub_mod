/* ghpath_lab.c - offline check of src\ghpath.h, the reader behind the
 * manager's GitHub mark.
 *
 * Two things are proven here, because a wrong mark on the About card is the
 * kind of bug nobody notices until someone compares it with the real logo:
 *
 *   1. the string literal the manager paints with is the icon file's path,
 *      byte for byte - RAW below is the `d` attribute exactly as the icon
 *      ships it, so a mis-split in the concatenated literal fails here;
 *   2. the parse is sane: one closed figure, every point inside the icon's
 *      own 0..24 box, and the box filled nearly edge to edge (a dropped
 *      number would show up as a figure that stops short).
 *
 *   cl /W4 /O2 /Fe:tools\ghpath_lab.exe tools\ghpath_lab.c
 *   tools\ghpath_lab.exe            (exit 0 = good)
 */
#include <stdio.h>
#include <string.h>
#include <math.h>

#include "../src/ghpath.h"

/* the icon's d attribute, one literal, copied from the icon file */
static const char RAW[] =
"M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12";

int main(void)
{
    GhPath g;
    float minX = 1e9f, minY = 1e9f, maxX = -1e9f, maxY = -1e9f;
    int i, bad = 0;

    printf("literal identical to the icon file : %s\n",
           strcmp(RAW, GH_MARK) == 0 ? "yes" : "NO");
    if (strcmp(RAW, GH_MARK) != 0) {
        printf("  painted: %s\n  icon   : %s\n", GH_MARK, RAW);
        bad++;
    }

    ghParse(&g, GH_MARK);
    printf("parsed                           : %s, %d cubic segment(s), "
           "closed=%d, overflow=%d\n", g.ok ? "to the end" : "FAILED",
           g.n, g.closed, g.overflow);
    if (!g.ok || !g.n || g.overflow)
        bad++;
    if (!g.closed) {
        printf("  the figure does not return to its start (%.3f,%.3f) -> "
               "(%.3f,%.3f)\n", g.sx, g.sy,
               g.n ? g.cube[g.n - 1].x : 0.0f,
               g.n ? g.cube[g.n - 1].y : 0.0f);
        bad++;
    }

    printf("figure starts at                 : %.3f,%.3f\n", g.sx, g.sy);
    for (i = 0; i < g.n; i++) {
        float v[6] = { g.cube[i].x1, g.cube[i].y1, g.cube[i].x2,
                       g.cube[i].y2, g.cube[i].x,  g.cube[i].y };
        int k;

        for (k = 0; k < 6; k += 2) {
            float x = v[k], y = v[k + 1];

            if (!(x >= 0.0f && x <= 24.0f && y >= 0.0f && y <= 24.0f)) {
                printf("  segment %d has a point outside the 24x24 box: "
                       "%.3f,%.3f\n", i, x, y);
                bad++;
            }
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
        }
    }
    printf("bounding box of control points   : x %.3f..%.3f  y %.3f..%.3f\n",
           minX, maxX, minY, maxY);
    printf("                             ->  %.3f x %.3f of the 24x24 box\n",
           maxX - minX, maxY - minY);
    if (maxX - minX < 23.5f || maxY - minY < 23.0f) {
        printf("  the figure stops short: a number was dropped\n");
        bad++;
    }
    if (fabs((double) g.sx - 12.0) > 0.001 ||
        fabs((double) g.sy - 0.297) > 0.001) {
        printf("  the mark should start top-center at 12,.297\n");
        bad++;
    }

    printf("\n%s (%d problem(s))\n", bad ? "FAIL" : "OK", bad);
    return bad ? 1 : 0;
}
