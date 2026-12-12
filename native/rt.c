// SPDX-License-Identifier: GPL-2.0
/*
 * rt: makes threads real-time threads, or ordinary ones again.
 *
 *   rt on <tid>...    SCHED_FIFO at priority 1, as Android's ActivityManager
 *                     makes the threads that draw the app in front. A thread
 *                     that one of them starts is an ordinary one
 *                     (SCHED_RESET_ON_FORK).
 *   rt off <tid>...   SCHED_OTHER; the nice value stays as it was
 *
 * Returns 0 when every thread is as asked, and 1 with a line on stderr for
 * each that is not.
 */
#include <errno.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

#ifndef SCHED_RESET_ON_FORK
#define SCHED_RESET_ON_FORK 0x40000000
#endif

int main(int argc, char **argv)
{
	struct sched_param sp;
	int policy, i, bad = 0;

	if (argc < 3 || (strcmp(argv[1], "on") != 0 && strcmp(argv[1], "off") != 0)) {
		fprintf(stderr, "usage: rt on|off <tid>...\n");
		return 2;
	}
	memset(&sp, 0, sizeof(sp));
	if (strcmp(argv[1], "on") == 0) {
		policy = SCHED_FIFO | SCHED_RESET_ON_FORK;
		sp.sched_priority = 1;
	} else {
		policy = SCHED_OTHER;
	}
	for (i = 2; i < argc; i++) {
		char *end;
		long tid;

		errno = 0;
		tid = strtol(argv[i], &end, 10);
		if (argv[i][0] == '\0' || *end != '\0' || errno != 0 || tid <= 0) {
			fprintf(stderr, "rt: %s: not a thread id\n", argv[i]);
			bad = 1;
			continue;
		}
		if (sched_setscheduler((pid_t)tid, policy, &sp) < 0) {
			fprintf(stderr, "rt: %ld: %s\n", tid, strerror(errno));
			bad = 1;
		}
	}
	return bad;
}
