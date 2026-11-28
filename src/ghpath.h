/* ghpath.h - the SVG path reader behind the manager's GitHub mark.
 *
 * The About card links to the project page and shows the project's own mark,
 * so the shape comes from the official icon (simple-icons, viewBox 0 0 24 24)
 * instead of a drawing that merely resembles it. That path uses two commands
 * only - moveto and curveto, absolute or relative - which makes a reader
 * small enough to check by eye, and small enough that nothing has to be
 * rasterized and shipped as a bitmap.
 *
 * The output is a list of absolute cubic segments in the icon's own 24x24
 * space: the caller scales it, so no floating point is baked in here and the
 * same parse serves any icon size and any DPI.
 *
 * Header-only, no Windows and no GDI+ dependency, so tools\ghpath_lab.c can
 * verify it on its own: the mark has to come out with its bounding box at the
 * 24x24 box and with the segments the icon actually has.
 */
#ifndef EXSTAR_GHPATH_H
#define EXSTAR_GHPATH_H

#include <stdlib.h>
#include <ctype.h>
#include <string.h>

#define GH_MAX_CUBES 128

/* The mark itself, verbatim from the icon file - one figure, moveto plus
 * curveto.  Kept here so the manager and tools\ghpath_lab.c read the same
 * bytes rather than two copies that can drift apart.  One literal, on
 * purpose: splitting it across lines has to keep every space between the
 * numbers, and tools\ghpath_lab.c compares the literal against the icon file
 * byte for byte, which is how an earlier split that dropped four of them was
 * caught before it ever reached the screen. */
static const char GH_MARK[] = "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12";

typedef struct {
    float x1, y1;      /* first control point                               */
    float x2, y2;      /* second control point                              */
    float x,  y;       /* end point (the start is the previous end)         */
} GhCube;

typedef struct {
    GhCube cube[GH_MAX_CUBES];
    int    n;
    float  sx, sy;     /* where the figure starts                           */
    int    closed;     /* the path ends on its own start point              */
    int    ok;         /* parsed to the end of the string                   */
    int    overflow;   /* a command was dropped for lack of room            */
} GhPath;

/* one number; numbers may run together ("5.373-12"), which is how the icon
 * spells them to stay short, so the scan stops exactly before a command
 * letter or the sign that opens the next number */
static const char *ghNum(const char *p, float *out)
{
    char *end = NULL;
    double v;

    while (*p == ' ' || *p == ',' || *p == '\t' || *p == '\r' || *p == '\n')
        p++;
    if (!*p || isalpha((unsigned char) *p))
        return NULL;
    v = strtod(p, &end);
    if (end == p)
        return NULL;
    *out = (float) v;
    return end;
}

static void ghParse(GhPath *g, const char *d)
{
    float cx = 0, cy = 0;               /* current point, icon space        */
    char cmd = 0;

    memset(g, 0, sizeof *g);
    while (*d) {
        if (isspace((unsigned char) *d)) {
            d++;
            continue;
        }
        if (isalpha((unsigned char) *d)) {
            cmd = *d++;
            continue;
        }
        if (!cmd)
            return;                     /* data before any command          */

        if (cmd == 'M' || cmd == 'm') {
            float x, y;

            if (!(d = ghNum(d, &x)) || !(d = ghNum(d, &y)))
                return;
            if (cmd == 'M') {
                cx = x;
                cy = y;
            } else {
                cx += x;
                cy += y;
            }
            g->sx = cx;
            g->sy = cy;
            /* further pairs after a moveto are implicit linetos; the mark
             * has none, and pretending otherwise would invent geometry */
            cmd = (cmd == 'M') ? 'L' : 'l';
            continue;
        }
        if (cmd == 'C' || cmd == 'c') {
            float a, b, c, e, f, h;

            if (!(d = ghNum(d, &a)) || !(d = ghNum(d, &b)) ||
                !(d = ghNum(d, &c)) || !(d = ghNum(d, &e)) ||
                !(d = ghNum(d, &f)) || !(d = ghNum(d, &h)))
                return;
            if (g->n >= GH_MAX_CUBES) {
                g->overflow = 1;
                return;
            }
            g->cube[g->n].x1 = (cmd == 'c') ? cx + a : a;
            g->cube[g->n].y1 = (cmd == 'c') ? cy + b : b;
            g->cube[g->n].x2 = (cmd == 'c') ? cx + c : c;
            g->cube[g->n].y2 = (cmd == 'c') ? cy + e : e;
            g->cube[g->n].x  = (cmd == 'c') ? cx + f : f;
            g->cube[g->n].y  = (cmd == 'c') ? cy + h : h;
            cx = g->cube[g->n].x;
            cy = g->cube[g->n].y;
            g->n++;
            continue;                   /* the next six numbers repeat it   */
        }
        return;                         /* anything else is not this icon   */
    }
    g->ok = 1;
    if (g->n) {
        float dx = g->cube[g->n - 1].x - g->sx;
        float dy = g->cube[g->n - 1].y - g->sy;

        if (dx < 0) dx = -dx;
        if (dy < 0) dy = -dy;
        g->closed = (dx < 0.01f && dy < 0.01f);
    }
}

#endif /* EXSTAR_GHPATH_H */
