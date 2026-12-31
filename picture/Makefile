# The JPEG decoder of the flo64 computer (jpeg.md). The model, the parts and the whole device:
#   make -j9 pixels   transform.v and pixels.v against the model (Icarus Verilog): 9 x 600 random MCUs, seed 9 without pauses
#   make -j8 stream   jpegstream.v against the model: 19 files: 3 of 60 random pictures, 9 with many damaged ones, 7 of 200 small ones with faults in the header
#   make -j9 device   the whole device: 12 files through the registers into the memory, 4 as they must be, 4 damaged, 4 with faults in the headers
#   make -j9 test     all: pixels, stream, device, the transform against IEEE 1180's limits; the model against libjpeg (Python with Pillow): 8 x 150 seeds
#   make safe         the same model with the compiler's checks of addresses and overflows, in WSL: 300 files of 10 damaged pictures
PYTHON ?= python
PARTS  := 0 1 2 3 4 5 6 7
PIXELS := 1 2 3 4 5 6 7 8 9
STREAM := 1 2 3 4 5 7 8 9 10 11 12 13 21 22 23 24 25 26 27
HEADS  := 21 22 23 24 25 26 27
DEVICE := 1 3 8 12 31 32 33 34 41 42 43 44

.PHONY: test ieee safe pixels stream $(STREAM:%=stream%) device $(DEVICE:%=device%) $(PARTS:%=model%) $(PIXELS:%=pixels%)
test: ieee $(PARTS:%=model%) pixels stream device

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

stream: $(STREAM:%=stream%)
$(STREAM:%=stream%): stream%: build/jpegstream_tb.vvp build/jpegmodel
	$(PYTHON) jpegrandom.py $* build/stream$*.jpg $(if $(filter $(HEADS),$*),200 heads,60 $(if $(filter-out 1 2 3,$*),hurt))
	build/jpegmodel trace build/stream$*.jpg build/stream$*.txt 7
	vvp -n $< +seed=$* +skip=7 +jpg=build/stream$*.jpg +trace=build/stream$*.txt > build/jpegstream$*.txt; cat build/jpegstream$*.txt; grep -q ' 0 wrong' build/jpegstream$*.txt

build/jpegstream_tb.vvp: jpegstream_tb.v jpegstream.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s jpegstream_tb -o $@ $^

# seed 1, 3, ..: ARGB8888, the others RGB565; two seeds for each SHRINK
FMT    = $$(($* % 2 + 1))
SHRINK = $$(($* / 2 % 4))
device: $(DEVICE:%=device%)
$(DEVICE:%=device%): device%: build/jpeg_tb.vvp build/jpegmodel
	$(PYTHON) jpegrandom.py $* build/device$*.jpg $(if $(filter 4%,$*),60 heads,$(if $(filter 3%,$*),$(if $(filter 3,$*),15,30 hurt),15))
	build/jpegmodel build/device$*.jpg build/device$*.raw fmt=$(FMT) shrink=$(SHRINK) fill skip=5 info=build/device$*.info > /dev/null
	vvp -n $< +seed=$* +fmt=$(FMT) +shrink=$(SHRINK) +jpg=build/device$*.jpg +raw=build/device$*.raw +info=build/device$*.info > build/jpeg$*.txt; cat build/jpeg$*.txt; grep -q ' 0 wrong' build/jpeg$*.txt

build/jpeg_tb.vvp: jpeg_tb.v jpeg.v jpegstream.v transform.v pixels.v jpegwrite.v ../display/blitport.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s jpeg_tb -o $@ $^
