# The JPEG decoder of the flo64 computer (jpeg.md). So far its model, the transform and the pixels:
#   make -j9 pixels   transform.v and pixels.v against the model (Icarus Verilog): 9 x 600 random MCUs, seed 9 without pauses
#   make -j9 test     both: pixels, and the transform against IEEE 1180's limits; the model against libjpeg (Python with Pillow): 8 x 150 seeds
#   make safe         the same model with the compiler's checks of addresses and overflows, in WSL: 300 files of 10 damaged pictures
PYTHON ?= python
PARTS  := 0 1 2 3 4 5 6 7
PIXELS := 1 2 3 4 5 6 7 8 9

.PHONY: test ieee safe pixels $(PARTS:%=model%) $(PIXELS:%=pixels%)
test: ieee $(PARTS:%=model%) pixels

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

# ---- the hardware
pixels: $(PIXELS:%=pixels%)
$(PIXELS:%=pixels%): pixels%: build/pixels_tb.vvp build/jpegmodel
	build/jpegmodel mcus build/mcu$*.txt $* 600
	vvp -n $< +seed=$* $(if $(filter 9,$*),+fast) +mcus=build/mcu$*.txt > build/pixels$*.txt; cat build/pixels$*.txt; grep -q ' 0 wrong' build/pixels$*.txt

build/pixels_tb.vvp: pixels_tb.v pixels.v transform.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s pixels_tb -o $@ $^
