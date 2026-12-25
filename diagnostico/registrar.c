#include <ApplicationServices/ApplicationServices.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static int cmp(const void *a, const void *b) { double x = *(double *)a - *(double *)b; return (x > 0) - (x < 0); }
int main(int c, char **v) {
    if (c < 2) return fprintf(stderr, "uso: registrar salida.csv [segundos]\n"), 1;
    double lim = c > 2 ? atof(v[2]) : 20, t0 = now(), pt = 0;
    FILE *f = fopen(v[1], "w"); if (!f) return perror(v[1]), 1;
    static double step[100000]; int n = 0, zig = 0; long reads = 0; double worst = 0;
    CGPoint p0 = {0}, d0 = {0}; int first = 1;
    fprintf(f, "ms,x,y\n");
    while (now() - t0 < lim && n < 100000) {
        usleep(100);
        CGEventRef e = CGEventCreate(NULL); CGPoint p = CGEventGetLocation(e); CFRelease(e); reads++;
        double t = now();
        if (first) { p0 = p; first = 0; }
        CGPoint d = { p.x - p0.x, p.y - p0.y };
        if (d.x == 0 && d.y == 0) continue;
        fprintf(f, "%.3f,%.2f,%.2f\n", (t - t0) * 1000, p.x, p.y);
        double a = hypot(d.x, d.y), b = hypot(d0.x, d0.y), dot = d.x * d0.x + d.y * d0.y;
        if (t - pt < 0.012 && a > 2 && b > 2 && dot < -0.7 * a * b) { zig++; worst = fmax(worst, fmin(a, b)); }
        if (t - pt < 0.05) step[n++] = a;
        p0 = p; d0 = d; pt = t;
    }
    fclose(f); qsort(step, n, sizeof *step, cmp);
    printf("lecturas/s %.0f | pasos %d | saltos de ida y vuelta %d (max %.1f px) | tamano del paso: medio %.1f, p90 %.1f, max %.1f px\n",
           reads / (now() - t0), n, zig, worst, n ? step[n / 2] : 0, n ? step[n * 9 / 10] : 0, n ? step[n - 1] : 0);
}
