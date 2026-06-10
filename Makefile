# Makefile — compiles the VSCodeOpener binary inside the app bundle.
#
# Requires: cc (Clang, provided by Xcode Command Line Tools)
#   Install with: xcode-select --install
#
# Targets:
#   make        Build the binary (native architecture)
#   make clean  Remove the compiled binary

CC      = cc
CFLAGS  = -Wall -Wextra -O2
LDFLAGS = -framework CoreFoundation

SOURCE = VSCodeOpener.c
TARGET = VSCodeOpener.app/Contents/MacOS/VSCodeOpener

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SOURCE)
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS)

clean:
	rm -f $(TARGET)
