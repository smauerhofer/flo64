# The JPEG decoder of the flo64 computer (jpeg.md). So far its model:
#   make -j8 test     the transform against IEEE 1180's limits; the model against libjpeg (Python with Pillow): 8 x 150 seeds
#   make safe         the same model with the compiler's checks of addresses and overflows, in WSL: 300 files of 10 damaged pictures
PYTHON ?= python
PARTS  := 0 1 2 3 4 5 6 7

.PHONY: test ieee safe $(PARTS:%=model%)
test: ieee $(PARTS:%=model%)

build/jpegmodel: jpegmodel.c
	mkdir -p build
	gcc -O2 -Wall -Wextra -o $@ $<

ieee: build/jpegmodel
	build/jpegmodel ieee

$(PARTS:%=model%): model%: build/jpegmodel
	$(PYTHON) jpegtest.py $$(($* * 150 + 1)) $$(($* * 150 + 151))

safe:
	$(PYTHON) jpegsafe.py
	MSYS_NO_PATHCONV=1 wsl -- timeout 300 sh jpegsafe.sh
