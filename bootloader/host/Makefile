CC ?= cc
CFLAGS ?= -std=c11 -O2 -Wall -Wextra -Werror -I../common
LDFLAGS ?=

BIN := a71boot-host
SRC := main.c ../common/a71boot.c ../common/sha256.c

.PHONY: all clean test

all: $(BIN)

$(BIN): $(SRC) ../common/a71boot.h ../common/sha256.h
	$(CC) $(CFLAGS) -o $@ $(SRC) $(LDFLAGS)

test: $(BIN)
	./run-tests.sh

clean:
	rm -f $(BIN)
