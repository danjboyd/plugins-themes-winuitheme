# This file is part of the GNUstep WinUI theme.
#
# header-shot, built against a Trellis checkout: make TRELLIS=/path/to/trellis

ifeq ($(GNUSTEP_MAKEFILES),)
 GNUSTEP_MAKEFILES := $(shell gnustep-config --variable=GNUSTEP_MAKEFILES 2>/dev/null)
endif

include $(GNUSTEP_MAKEFILES)/common.make

TOOL_NAME = header-shot
header-shot_OBJC_FILES = header-shot.m
header-shot_NEEDS_GUI = yes
header-shot_TOOL_LIBS = -lTrellis -lTrellisEngine
override ADDITIONAL_OBJCFLAGS += -fobjc-arc -fblocks -Wall
ADDITIONAL_INCLUDE_DIRS += -I$(TRELLIS)/Source/Engine -I$(TRELLIS)/Source/View
ADDITIONAL_LIB_DIRS += -L$(TRELLIS)/obj

include $(GNUSTEP_MAKEFILES)/tool.make
