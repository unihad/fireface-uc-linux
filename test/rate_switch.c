// SPDX-License-Identifier: GPL-2.0-only
// Reproduce a rate switch during operation (like PipeWire), without PipeWire.
// Plays 1 kHz on an output (default 11 = ADAT 1, TOSLINK loopback), captures 18 channels
// and checks the spacing of the zero crossings on the input (default 11)
// (clean = every rate/1000).
//
//   gcc -O2 -o rate_switch rate_switch.c -lasound -lm
//   ./rate_switch [-d hw:FirefaceUC] [-m same|reopen] [-p 256] [-o 11] [-i 11] 48000 96000 ...
//     same:   drop → hw_free → hw_params with new rate on the same handles
//     reopen: close and reopen the handles (like a fresh start)
#include <alsa/asoundlib.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CH 18
static int OUT = 11, IN = 11;	/* ADAT 1 → ADAT input 1 */

static const char *dev = "hw:FirefaceUC";
static unsigned int period = 256;

static void die(const char *what, int err)
{
	fprintf(stderr, "%s: %s\n", what, snd_strerror(err));
	exit(1);
}

static void setup(snd_pcm_t *h, unsigned int rate)
{
	snd_pcm_hw_params_t *hw;
	snd_pcm_uframes_t p = period, b = period * 3;
	int err;

	snd_pcm_hw_params_alloca(&hw);
	snd_pcm_hw_params_any(h, hw);
	snd_pcm_hw_params_set_access(h, hw, SND_PCM_ACCESS_RW_INTERLEAVED);
	snd_pcm_hw_params_set_format(h, hw, SND_PCM_FORMAT_FLOAT_LE);
	snd_pcm_hw_params_set_channels(h, hw, CH);
	if ((err = snd_pcm_hw_params_set_rate(h, hw, rate, 0)) < 0)
		die("rate", err);
	snd_pcm_hw_params_set_period_size_near(h, hw, &p, NULL);
	snd_pcm_hw_params_set_buffer_size_near(h, hw, &b);
	if ((err = snd_pcm_hw_params(h, hw)) < 0)
		die("hw_params", err);

	/* only the common snd_pcm_start counts, not the lead-in writing */
	snd_pcm_sw_params_t *sw;

	snd_pcm_sw_params_alloca(&sw);
	snd_pcm_sw_params_current(h, sw);
	snd_pcm_sw_params_set_start_threshold(h, sw, b * 2);
	if ((err = snd_pcm_sw_params(h, sw)) < 0)
		die("sw_params", err);
}

static void open_both(snd_pcm_t **pb, snd_pcm_t **cp)
{
	int err;

	if ((err = snd_pcm_open(pb, dev, SND_PCM_STREAM_PLAYBACK, 0)) < 0)
		die("open playback", err);
	if ((err = snd_pcm_open(cp, dev, SND_PCM_STREAM_CAPTURE, 0)) < 0)
		die("open capture", err);
}

/* one phase: run for 2 s, evaluate input 3 */
static void run(snd_pcm_t *pb, snd_pcm_t *cp, unsigned int rate)
{
	unsigned int total = rate * 2, done = 0, n_idx = 0, ok = 0, bad = 0, i;
	float *pbuf = calloc(period * CH, sizeof(float));
	float *cbuf = calloc(period * CH, sizeof(float));
	float prev = 0, peak = 0;
	long last = -1, frame = 0;
	static double phase;
	int err;

	/* start together: write the lead-in, then start both via the link */
	if ((err = snd_pcm_link(cp, pb)) < 0)
		die("link", err);
	snd_pcm_prepare(cp);
	for (i = 0; i < 2; i++)
		snd_pcm_writei(pb, pbuf, period);
	if ((err = snd_pcm_start(cp)) < 0)
		die("start", err);

	while (done < total) {
		for (i = 0; i < period; i++) {
			pbuf[i * CH + OUT - 1] = 0.3f * sinf(phase);
			phase += 2 * M_PI * 1000.0 / rate;
		}
		if ((err = snd_pcm_writei(pb, pbuf, period)) < 0) {
			fprintf(stderr, "  xrun playback\n");
			snd_pcm_prepare(pb);
		}
		err = snd_pcm_readi(cp, cbuf, period);
		if (err < 0) {
			fprintf(stderr, "  xrun capture\n");
			snd_pcm_prepare(cp);
			snd_pcm_start(cp);
			continue;
		}
		for (i = 0; i < (unsigned int)err; i++, frame++) {
			float v = cbuf[i * CH + IN - 1];

			if (frame > (long)rate / 2 && fabsf(v) > peak)
				peak = fabsf(v);

			if (frame > (long)rate / 2 && prev < 0 && v >= 0) {
				if (last >= 0) {
					long gap = frame - last;

					if (labs(gap - (long)(rate / 1000)) <= 1)
						ok++;
					else
						bad++;
				}
				last = frame;
				n_idx++;
			}
			prev = v;
		}
		done += err;
	}
	snd_pcm_drop(cp);
	snd_pcm_unlink(cp);
	printf("  %6u Hz: %u periods clean, %u deviating, peak %.1f dBFS%s\n", rate, ok, bad,
	       20 * log10f(peak + 1e-12f), n_idx < 10 ? " (hardly any signal – cable?)" : "");
	free(pbuf);
	free(cbuf);
}

int main(int argc, char **argv)
{
	const char *mode = "same";
	snd_pcm_t *pb, *cp;
	int opt, first = 1;

	while ((opt = getopt(argc, argv, "d:m:p:o:i:")) != -1) {
		switch (opt) {
		case 'd': dev = optarg; break;
		case 'm': mode = optarg; break;
		case 'p': period = atoi(optarg); break;
		case 'o': OUT = atoi(optarg); break;
		case 'i': IN = atoi(optarg); break;
		default: return 1;
		}
	}
	if (optind >= argc) {
		fprintf(stderr, "specify rates, e.g. 48000 96000 48000\n");
		return 1;
	}
	setvbuf(stdout, NULL, _IOLBF, 0);
	printf("mode %s, period %u\n", mode, period);
	open_both(&pb, &cp);
	for (; optind < argc; optind++) {
		unsigned int rate = atoi(argv[optind]);

		if (!first) {
			if (!strcmp(mode, "reopen")) {
				snd_pcm_close(pb);
				snd_pcm_close(cp);
				open_both(&pb, &cp);
			} else {
				snd_pcm_hw_free(pb);
				snd_pcm_hw_free(cp);
			}
		}
		first = 0;
		setup(pb, rate);
		setup(cp, rate);
		run(pb, cp, rate);
	}
	snd_pcm_close(pb);
	snd_pcm_close(cp);
	return 0;
}
