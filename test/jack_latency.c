// SPDX-License-Identifier: GPL-2.0-only
// Roundtrip latency via JACK (intended for pipewire-jack): one client with one input and one
// output port, pulse and search in the same process callback – the way a DAW with a JACK backend
// works. Measures the pass-through: output pulse until it returns at the input
// (via the cable), in frames of the JACK callback. No app lead time as with the ALSA plugin.
//
//   gcc -O2 -Wall -o jack_latency jack_latency.c -ljack
//   PIPEWIRE_QUANTUM=64/48000 pw-jack ./jack_latency [-o PORT] [-i PORT] [-c 10] [-t SEC]
//     -o / -i: JACK ports to connect (default: phones left / input 3 of the UC via the
//              PipeWire loopbacks), -c number of measurements, -t long run (count xruns)
#include <jack/jack.h>
#include <math.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static jack_port_t *pin, *pout;
static jack_nframes_t gap;		/* spacing of the pulses in frames */
static long frame;			/* frames since start, only in the callback */
static long last_pulse = -1;		/* frame of the last pulse */
static atomic_long result = -1;		/* last measured latency */
static atomic_int hits, xruns;

static int process(jack_nframes_t n, void *arg)
{
	float *in = jack_port_get_buffer(pin, n);
	float *out = jack_port_get_buffer(pout, n);

	(void)arg;
	memset(out, 0, n * sizeof(float));
	for (jack_nframes_t f = 0; f < n; f++) {
		long t = frame + f;

		if (t % gap == 0 && t > 0) {
			out[f] = 0.9f;
			last_pulse = t;
		}
		if (last_pulse >= 0 && fabsf(in[f]) > 0.25f && t - last_pulse < (long)gap / 2) {
			atomic_store(&result, t - last_pulse);
			atomic_fetch_add(&hits, 1);
			last_pulse = -1;
		}
	}
	frame += n;
	return 0;
}

static int xrun(void *arg)
{
	(void)arg;
	atomic_fetch_add(&xruns, 1);
	return 0;
}

int main(int argc, char **argv)
{
	const char *oport = "Fireface UC Output 7/8:playback_FL";
	const char *iport = "Fireface UC Input 3:capture_MONO";
	int count = 10, seconds = 0, opt;

	while ((opt = getopt(argc, argv, "o:i:c:t:")) != -1) {
		switch (opt) {
		case 'o': oport = optarg; break;
		case 'i': iport = optarg; break;
		case 'c': count = atoi(optarg); break;
		case 't': seconds = atoi(optarg); break;
		default: fprintf(stderr, "see header comment\n"); return 1;
		}
	}
	setvbuf(stdout, NULL, _IOLBF, 0);

	jack_client_t *c = jack_client_open("uc_latency", JackNoStartServer, NULL);
	if (!c) {
		fprintf(stderr, "no JACK server (start with pw-jack?)\n");
		return 1;
	}
	jack_nframes_t rate = jack_get_sample_rate(c);
	gap = rate / 2;
	pin = jack_port_register(c, "in", JACK_DEFAULT_AUDIO_TYPE, JackPortIsInput, 0);
	pout = jack_port_register(c, "out", JACK_DEFAULT_AUDIO_TYPE, JackPortIsOutput, 0);
	jack_set_process_callback(c, process, NULL);
	jack_set_xrun_callback(c, xrun, NULL);
	if (jack_activate(c)) {
		fprintf(stderr, "activate failed\n");
		return 1;
	}
	if (jack_connect(c, jack_port_name(pout), oport) || jack_connect(c, iport, jack_port_name(pin))) {
		fprintf(stderr, "connecting failed. Available ports:\n");
		const char **p = jack_get_ports(c, NULL, JACK_DEFAULT_AUDIO_TYPE, 0);
		for (int i = 0; p && p[i]; i++)
			fprintf(stderr, "  %s\n", p[i]);
		return 1;
	}

	jack_nframes_t bs = jack_get_buffer_size(c);
	long mn = 1L << 30, mx = -1, sum = 0, cur = -1;
	int changes = 0, seen = 0, samples = 0, wanted = seconds ? seconds * 2 : count;
	for (int ticks = 0; seen < wanted && ticks < wanted * 4 + 20; ticks++) {
		usleep(500000);
		int h = atomic_load(&hits);
		if (h == seen)
			continue;
		seen = h;
		long l = atomic_load(&result);
		if (cur >= 0 && l != cur) {
			printf("latency changed: %ld -> %ld frames\n", cur, l);
			changes++;
		}
		cur = l;
		sum += l;
		samples++;
		if (l < mn) mn = l;
		if (l > mx) mx = l;
	}
	jack_client_close(c);
	if (!seen) {
		printf("no pulse detected – check ports/cable/level\n");
		return 1;
	}
	printf("JACK %u Hz, buffer %u: pass-through %.0f frames = %.2f ms (min %ld, max %ld, %d measurements), "
	       "xruns %d, latency changes %d\n", rate, bs, (double)sum / samples, 1000.0 * sum / samples / rate,
	       mn, mx, seen, atomic_load(&xruns), changes);
	return 0;
}
