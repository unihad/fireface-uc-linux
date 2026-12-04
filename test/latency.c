// SPDX-License-Identifier: GPL-2.0-only
// Roundtrip latency of the Fireface UC directly via ALSA (PipeWire must release the device).
// Cable from an output to an input; a pulse is played and searched for in the capture
// stream. Playback and capture are started together via snd_pcm_link.
//
//   gcc -O2 -o latency latency.c -lasound -lm
//   ./latency [-d hw:FirefaceUC] [-o 7] [-i 3] [-p 128] [-n 2] [-r 48000] [-c 10] [-t SEC]
//     -o output 1–18 (7 = phones left), -i input 1–18,
//     -p period in frames, -n periods in the buffer, -c number of measurements,
//     -t long run: run for this many seconds, count xruns and restart,
//        report every latency change (hint of lost or duplicated packets)
//     -D capture device, if different from -d; -P/-Q channels playback/capture
//        (default: 18, the driver has 18 channels at every rate). Via PipeWire, as an app sees it:
//          ./latency -d pipewire:NODE=fireface_uc.out_78 -D pipewire:NODE=fireface_uc.in_3 -P 2 -Q 1 -o 1 -i 1
//        If the streams cannot be linked, the start offset is unknown; then what counts is
//        "pass-through" (input → app → output, like monitoring in a DAW): playback lead time
//        + measured value, independent of the offset, because reading and writing run in lockstep.
#include <alsa/asoundlib.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* The driver has 18 channels at every rate (missing ADAT channels at 2×/4× are silent) */
static int PCH = 18, CCH = 18;

static void die(const char *what, int err)
{
	fprintf(stderr, "%s: %s\n", what, snd_strerror(err));
	exit(1);
}

static snd_pcm_t *open_pcm(const char *dev, snd_pcm_stream_t dir, int ch, unsigned rate,
			   snd_pcm_uframes_t period, unsigned nper)
{
	snd_pcm_t *pcm;
	snd_pcm_hw_params_t *hw;
	snd_pcm_sw_params_t *sw;
	snd_pcm_uframes_t buf = period * nper;
	int err;

	if ((err = snd_pcm_open(&pcm, dev, dir, 0)) < 0)
		die(dir == SND_PCM_STREAM_PLAYBACK ? "open playback" : "open capture", err);
	snd_pcm_hw_params_alloca(&hw);
	snd_pcm_hw_params_any(pcm, hw);
	snd_pcm_hw_params_set_access(pcm, hw, SND_PCM_ACCESS_RW_INTERLEAVED);
	snd_pcm_hw_params_set_format(pcm, hw, SND_PCM_FORMAT_FLOAT_LE);
	snd_pcm_hw_params_set_channels(pcm, hw, ch);
	snd_pcm_hw_params_set_rate(pcm, hw, rate, 0);
	snd_pcm_hw_params_set_period_size_near(pcm, hw, &period, NULL);
	snd_pcm_hw_params_set_buffer_size_near(pcm, hw, &buf);
	if ((err = snd_pcm_hw_params(pcm, hw)) < 0)
		die("hw_params", err);
	snd_pcm_hw_params_get_period_size(hw, &period, NULL);
	snd_pcm_hw_params_get_buffer_size(hw, &buf);
	fprintf(stderr, "%s: period %lu, buffer %lu frames\n",
		dir == SND_PCM_STREAM_PLAYBACK ? "playback" : "capture ", period, buf);
	snd_pcm_sw_params_alloca(&sw);
	snd_pcm_sw_params_current(pcm, sw);
	snd_pcm_sw_params_set_start_threshold(pcm, sw, dir == SND_PCM_STREAM_PLAYBACK ? buf * 2 : 1 << 30);
	snd_pcm_sw_params_set_avail_min(pcm, sw, period);
	snd_pcm_sw_params(pcm, sw);
	return pcm;
}

static void now(char *buf, size_t n)
{
	time_t t = time(NULL);
	strftime(buf, n, "%H:%M:%S", localtime(&t));
}

static int linked;

/* Fill the buffer with silence and start both streams (linked: together) */
static void start_streams(snd_pcm_t *pb, snd_pcm_t *cp, float *pbuf, snd_pcm_uframes_t period)
{
	snd_pcm_uframes_t bufsz, psz;
	int err;

	snd_pcm_drop(pb);
	snd_pcm_prepare(pb);
	if (!linked) {
		snd_pcm_drop(cp);
		snd_pcm_prepare(cp);
	}
	snd_pcm_get_params(pb, &bufsz, &psz);
	memset(pbuf, 0, period * PCH * sizeof(float));
	for (snd_pcm_uframes_t f = 0; f < bufsz; f += period)
		if ((err = snd_pcm_writei(pb, pbuf, period)) < 0)
			die("prefill", err);
	if ((err = snd_pcm_start(pb)) < 0)
		die("start", err);
	if (!linked && (err = snd_pcm_start(cp)) < 0)
		die("start capture", err);
}

int main(int argc, char **argv)
{
	const char *dev = "hw:FirefaceUC", *cdev = NULL;
	int out = 7, in = 3, count = 10, seconds = 0, opt, pch = 0, cch = 0;
	unsigned rate = 48000, nper = 2;
	snd_pcm_uframes_t period = 128;

	while ((opt = getopt(argc, argv, "d:D:P:Q:o:i:p:n:r:c:t:")) != -1) {
		switch (opt) {
		case 'd': dev = optarg; break;
		case 'D': cdev = optarg; break;
		case 'P': pch = atoi(optarg); break;
		case 'Q': cch = atoi(optarg); break;
		case 'o': out = atoi(optarg); break;
		case 'i': in = atoi(optarg); break;
		case 'p': period = atoi(optarg); break;
		case 'n': nper = atoi(optarg); break;
		case 'r': rate = atoi(optarg); break;
		case 'c': count = atoi(optarg); break;
		case 't': seconds = atoi(optarg); break;
		default: fprintf(stderr, "see header comment\n"); return 1;
		}
	}
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (pch)
		PCH = pch;
	if (cch)
		CCH = cch;
	if (!cdev)
		cdev = dev;

	snd_pcm_t *pb = open_pcm(dev, SND_PCM_STREAM_PLAYBACK, PCH, rate, period, nper);
	snd_pcm_t *cp = open_pcm(cdev, SND_PCM_STREAM_CAPTURE, CCH, rate, period, nper);
	int err = snd_pcm_link(pb, cp);
	linked = err >= 0;
	if (!linked)
		fprintf(stderr, "snd_pcm_link: %s – streams started separately\n", snd_strerror(err));

	/*
	 * Playback and capture frames run in sync from the common start.
	 * One pulse every 0.5 s; after an xrun both counters start again at 0.
	 */
	long gap = rate / 2;
	long total = seconds ? (long)rate * seconds : (long)rate * (count + 1) / 2;
	float *pbuf = calloc(period * PCH, sizeof(float));
	float *cbuf = calloc(period * CCH, sizeof(float));
	long pframe, cframe, last_hit, done = 0;
	long cur_lat = -1, changes = 0;
	double sum = 0, mn = 1e9, mx = 0;
	int hits = 0, xruns = 0;
	char ts[16];

restart:
	start_streams(pb, cp, pbuf, period);
	snd_pcm_uframes_t bufsz, psz;
	snd_pcm_get_params(pb, &bufsz, &psz);
	pframe = bufsz;
	cframe = 0;
	last_hit = -gap;

	while (done < total) {
		snd_pcm_sframes_t n = snd_pcm_readi(cp, cbuf, period);
		if (n < 0) {
			now(ts, sizeof(ts));
			printf("%s capture xrun (%s) after %.1f s\n", ts, snd_strerror(n), (double)done / rate);
			if (!seconds)
				return 1;
			xruns++;
			goto restart;
		}
		for (long f = 0; f < n; f++) {
			float v = fabsf(cbuf[f * CCH + (in - 1)]);
			long abs_f = cframe + f;
			if (v > 0.25f && abs_f - last_hit > gap / 2 && abs_f >= gap) {
				long lat = abs_f - (abs_f / gap) * gap;  /* pulses at multiples of gap */
				last_hit = abs_f;
				if (lat > gap / 2)
					lat -= gap;	/* started separately: offset can be negative */
				if (cur_lat >= 0 && lat != cur_lat) {
					now(ts, sizeof(ts));
					printf("%s latency changed: %ld -> %ld frames\n", ts, cur_lat, lat);
					changes++;
				}
				cur_lat = lat;
				hits++;
				sum += lat;
				if (lat < mn) mn = lat;
				if (lat > mx) mx = lat;
			}
		}
		cframe += n;
		done += n;

		memset(pbuf, 0, period * PCH * sizeof(float));
		for (long f = 0; f < (long)period; f++)
			if ((pframe + f) % gap == 0)
				pbuf[f * PCH + (out - 1)] = 0.9f;
		n = snd_pcm_writei(pb, pbuf, period);
		if (n < 0) {
			now(ts, sizeof(ts));
			printf("%s playback xrun (%s) after %.1f s\n", ts, snd_strerror(n), (double)done / rate);
			if (!seconds)
				return 1;
			xruns++;
			goto restart;
		}
		pframe += n;
		if (seconds && done % (rate * 60) < period) {
			now(ts, sizeof(ts));
			printf("%s %ld min: %d pulses, latency %ld, xruns %d\n", ts, done / rate / 60,
			       hits, cur_lat, xruns);
		}
	}
	if (!hits) {
		printf("no pulse detected – check cable/input/level\n");
		return 1;
	}
	printf("period %lu × %u: roundtrip %.0f frames = %.2f ms (min %.0f, max %.0f, %d measurements)\n",
	       period, nper, sum / hits, 1000.0 * sum / hits / rate, mn, mx, hits);
	if (!linked)
		printf("  started separately – pass-through = lead time %lu + measured value = %.0f frames = %.2f ms\n",
		       bufsz, bufsz + sum / hits, 1000.0 * (bufsz + sum / hits) / rate);
	if (seconds)
		printf("long run %d s: %d xruns, %ld latency changes\n", seconds, xruns, changes);
	return xruns || changes;
}
