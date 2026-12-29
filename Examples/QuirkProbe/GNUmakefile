# This file is part of the GNUstep WinUI theme.

ifeq ($(GNUSTEP_MAKEFILES),)
 GNUSTEP_MAKEFILES := $(shell gnustep-config --variable=GNUSTEP_MAKEFILES 2>/dev/null)
endif
ifeq ($(GNUSTEP_MAKEFILES),)
 $(error You need to set GNUSTEP_MAKEFILES before compiling!)
endif

include $(GNUSTEP_MAKEFILES)/common.make

APP_NAME = QuirkProbe
QuirkProbe_APPLICATION_ICON =
QuirkProbe_PRINCIPAL_CLASS = NSApplication

QuirkProbe_OBJC_FILES = \
	main.m \
	QuirkProbe.m \
	QuirkProbeDialogs.m

QuirkProbe_RESOURCE_FILES = \
	NibProbe.xib

QuirkProbe_HEADER_FILES = \
	QuirkProbe.h

# Windows only: MSYS2's library directory, and GDI for the checks that
# read the screen (mica-chrome). The probe's Windows code is under
# #ifdef _WIN32, so on Linux (linux-parity.yml) it builds without them.
ifneq ($(findstring mingw,$(GNUSTEP_TARGET_OS))$(findstring windows,$(GNUSTEP_TARGET_OS)),)
ADDITIONAL_LDFLAGS += -L/clang64/lib
ADDITIONAL_GUI_LIBS += -lgdi32 -ladvapi32
endif
ADDITIONAL_OBJCFLAGS += -Wno-import

include $(GNUSTEP_MAKEFILES)/application.make
