# The sound of the flo64 computer (audio.md).
#   make -j9 test      all: the sound, then the MP3 decoder's parts (mp3.md) against its model
#   make -j8 mp3       only the MP3 decoder: 240 random blocks through the filters, 9 random streams through the stream's part,
#                      4 files and 48 blocks through the whole device (3 minutes)
#   make streams       the model against minimp3's results, if they are in build/minimp3
# The sound: a test bench (Icarus Verilog), six runs with random accesses, two with whole banks, and the clock with Gowin's model of the PLL
# The HDMI side is tested in ../display (make sounds).
GW_SH ?= gw_sh
PYTHON ?= python
SEEDS := 1 2 3 4 5 6
WHOLE := 7 8
MP3   := 1 2 3 4 5 6
FLOW  := 1 2 3 4 5 6 7 8 15
FILES := 1 2 3 4
GOS   := 1 2 3 4
VECTORS := build/minimp3/vectors

.PHONY: test pll mp3 streams $(MP3:%=mp3%) $(FLOW:%=flow%) $(FILES:%=file%) $(GOS:%=go%) $(SEEDS:%=test%) $(WHOLE:%=whole%)
test: $(SEEDS:%=test%) $(WHOLE:%=whole%) pll mp3

$(SEEDS:%=test%): test%: build/sound_tb.vvp
	vvp -n $< +seed=$* +frames=6000 > build/sound$*.txt; cat build/sound$*.txt; grep -q ' 0 wrong' build/sound$*.txt

$(WHOLE:%=whole%): whole%: build/sound_tb.vvp
	vvp -n $< +seed=$* +full +frames=36000 > build/whole$*.txt; cat build/whole$*.txt; grep -q ' 0 wrong' build/whole$*.txt

build/sound_tb.vvp: sound_tb.v sound.v speaker.v ../uart/fifo.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s sound_tb -o $@ $^

pll: build/pll_tb.vvp
	vvp -n $< > build/pll.txt; cat build/pll.txt; grep -q ' 0 wrong' build/pll.txt

# Gowin's model stays in Gowin's folder: only what is needed is taken out of there for the build
build/pll_tb.vvp: pll_tb.v pll.v
	mkdir -p build
	awk '/^module (GSR|PLL) *\(/ {p = 1} p {print} /^endmodule/ {p = 0}' "$$(dirname "$$(command -v $(GW_SH))")/../simlib/gw5a/prim_sim.v" > build/parts.v
	iverilog -g2012 -s pll_tb -o $@ $^ build/parts.v 2> build/pll_tb.log || (cat build/pll_tb.log; false)

# ---- the MP3 decoder
mp3: $(MP3:%=mp3%) $(FLOW:%=flow%) $(FILES:%=file%) $(GOS:%=go%)
$(MP3:%=mp3%): mp3%: build/mp3filter_tb.vvp build/mp3model
	build/mp3model random build/blocks$*.txt $* 40
	vvp -n $< +blocks=build/blocks$*.txt > build/mp3filter$*.txt; cat build/mp3filter$*.txt; grep -q ' 0 wrong' build/mp3filter$*.txt

build/mp3filter_tb.vvp: mp3filter_tb.v mp3filter.v build/mp3tab.h
	iverilog -g2005 -Wall -Wno-timescale -s mp3filter_tb -o $@ mp3filter_tb.v mp3filter.v

$(FLOW:%=flow%): flow%: build/mp3stream_tb.vvp build/mp3model
	$(PYTHON) mp3random.py $* 80 build/flow$*.mp3
	build/mp3model build/flow$*.mp3 build/flow$*.pcm trace build/flow$*.txt
	vvp -n $< +seed=$* +stream=build/flow$*.mp3 +trace=build/flow$*.txt > build/mp3stream$*.txt; cat build/mp3stream$*.txt; grep -q ' 0 wrong' build/mp3stream$*.txt

# the whole device: files 3 and 4 go to the sound
$(FILES:%=file%): file%: build/mp3_tb.vvp build/mp3model
	$(PYTHON) mp3random.py $* 12 build/file$*.mp3
	build/mp3model build/file$*.mp3 build/file$*.pcm both build/file$*.info
	vvp -n $< +seed=$* $(if $(filter 3 4,$*),+sound) +stream=build/file$*.mp3 +pcm=build/file$*.pcm +info=build/file$*.info > build/mp3file$*.txt; cat build/mp3file$*.txt; grep -q ' 0 wrong' build/mp3file$*.txt

$(GOS:%=go%): go%: build/mp3_tb.vvp build/mp3model
	build/mp3model random build/go$*.txt $* 12
	vvp -n $< +seed=$* +blocks=build/go$*.txt > build/mp3go$*.txt; cat build/mp3go$*.txt; grep -q ' 0 wrong' build/mp3go$*.txt

build/mp3_tb.vvp: mp3_tb.v mp3.v mp3stream.v mp3filter.v build/mp3tab.h
	iverilog -g2005 -Wall -Wno-timescale -s mp3_tb -o $@ mp3_tb.v mp3.v mp3stream.v mp3filter.v

build/mp3stream_tb.vvp: mp3stream_tb.v mp3stream.v build/mp3tab.h
	iverilog -g2005 -Wall -Wno-timescale -s mp3stream_tb -o $@ mp3stream_tb.v mp3stream.v

build/mp3tab.h: mp3tables.py
	mkdir -p build
	$(PYTHON) $<

build/mp3model: mp3model.c build/mp3tab.h
	gcc -O2 -Wall -o $@ $<

# https://github.com/lieff/minimp3 (CC0), commit 928adbc: its folder vectors belongs into build/minimp3. Not part of this project
streams: build/mp3model
	$(PYTHON) mp3streams.py $(VECTORS)
