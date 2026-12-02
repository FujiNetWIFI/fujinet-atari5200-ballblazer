# bb-relay -- the Ballblazer (Atari 5200) netplay relay, in C.
CC       ?= cc
CFLAGS   ?= -std=c11 -O2 -g -Wall -Wextra -Wshadow -Wvla -Wpointer-arith
CPPFLAGS += -D_GNU_SOURCE
LDLIBS   := -lpthread

TARGET := bb-relay
SRCS   := src/bb-relay.c src/lobby.c
HDRS   := src/lobby.h

.PHONY: all strict asan clean

all: $(TARGET)

$(TARGET): $(SRCS) $(HDRS)
	$(CC) $(CFLAGS) $(CPPFLAGS) -o $@ $(SRCS) $(LDLIBS)

# no warnings, at all
strict: CFLAGS += -Werror
strict: clean $(TARGET)

# ASan/UBSan: a latent bug takes the relay down, there is no exception net
asan: CFLAGS := -std=c11 -O1 -g -Wall -Wextra -Wshadow \
                -fsanitize=address,undefined -fno-omit-frame-pointer
asan: clean $(TARGET)

clean:
	$(RM) $(TARGET)
