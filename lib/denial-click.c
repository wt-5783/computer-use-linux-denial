#include <fcntl.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc != 5) {
    fprintf(stderr, "usage: %s X Y SCREEN_W SCREEN_H\n", argv[0]);
    return 2;
  }
  int x = atoi(argv[1]), y = atoi(argv[2]), sw = atoi(argv[3]),
      sh = atoi(argv[4]);
  int fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
  if (fd < 0) {
    perror("open /dev/uinput");
    return 1;
  }
  ioctl(fd, UI_SET_EVBIT, EV_KEY);
  ioctl(fd, UI_SET_EVBIT, EV_ABS);
  ioctl(fd, UI_SET_EVBIT, EV_SYN);
  ioctl(fd, UI_SET_KEYBIT, BTN_LEFT);

  struct uinput_abs_setup ax = {0};
  ax.code = ABS_X;
  ax.absinfo.maximum = sw;
  if (ioctl(fd, UI_ABS_SETUP, &ax) < 0) {
    perror("UI_ABS_SETUP X");
    return 1;
  }
  ax.code = ABS_Y;
  ax.absinfo.maximum = sh;
  if (ioctl(fd, UI_ABS_SETUP, &ax) < 0) {
    perror("UI_ABS_SETUP Y");
    return 1;
  }

  struct uinput_setup setup = {0};
  strcpy(setup.name, "denial-wm-pointer");
  if (ioctl(fd, UI_DEV_SETUP, &setup) < 0) {
    perror("UI_DEV_SETUP");
    return 1;
  }
  if (ioctl(fd, UI_DEV_CREATE) < 0) {
    perror("UI_DEV_CREATE");
    return 1;
  }
  usleep(300000);

  struct input_event ev;
  memset(&ev, 0, sizeof(ev));
#define EMIT(t, c, v)                                                          \
  do {                                                                         \
    ev.type = t;                                                               \
    ev.code = c;                                                               \
    ev.value = v;                                                              \
    if (write(fd, &ev, sizeof(ev)) < 0) {                                      \
      perror("emit");                                                          \
      ioctl(fd, UI_DEV_DESTROY);                                               \
      return 1;                                                                \
    }                                                                          \
  } while (0)
  EMIT(EV_ABS, ABS_X, x);
  EMIT(EV_ABS, ABS_Y, y);
  EMIT(EV_SYN, SYN_REPORT, 0);
  usleep(80000);
  EMIT(EV_KEY, BTN_LEFT, 1);
  EMIT(EV_SYN, SYN_REPORT, 0);
  usleep(60000);
  EMIT(EV_KEY, BTN_LEFT, 0);
  EMIT(EV_SYN, SYN_REPORT, 0);
  usleep(120000);
  ioctl(fd, UI_DEV_DESTROY);
  close(fd);
  return 0;
}
