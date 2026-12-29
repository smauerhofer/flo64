# verilate.sh: the video unit's bench (video_tb.v) with Verilator, about 200 times as fast as Icarus Verilog. Verilator writes C++ here (it comes
# with the OSS CAD Suite); the C++ is compiled and run in WSL, as it needs a g++ with coroutines (10 or later). Called by the Makefile.
#   sh verilate.sh build NAME FILES...     build/vl_NAME/run; NAME small: with SMALL (video_tb.v)
#   sh verilate.sh run NAME RUNS...        RUNS: mode-scale-seed-frames-lines, with an l behind it: +late, an s: +slow=3. 12 side by side
#   sh verilate.sh one NAME RUN            (in WSL)
#   NAME computer, boot, forth: the whole computer (../computer/Makefile, which runs build/vl_NAME/run itself)
#   NAME forthlive: the same with LIVE (../forth/forth_tb.v)
#   NAME hdmi, or hdmi and more: HDMI with the sound (hdmi_tb.v); RUNS: the modes
#   NAME blit: the blitter's bench (blitter_tb.v); RUNS: seed-batches-slow, or seed-batches-slow-operation
WHAT=$1
N=$2
shift 2
D=build/vl_$N
case $WHAT in
build)
    mkdir -p "$D"
    ROOT=$(cygpath -m "$(dirname "$(command -v verilator)")/..")
    LINUX=$(echo "$ROOT" | sed 's#^\(.\):#/mnt/\L\1#')
    case $N in small*) F=-DSMALL;; forthlive) F=-DLIVE;; *) F=;; esac
    case $N in blit*) TOP=blitter_tb;; hdmi*) TOP=hdmi_tb;; computer) TOP=computer_tb;; boot) TOP=boot_tb;; forth*) TOP=forth_tb;; *) TOP=video_tb;; esac
    # --no-MMD: no files with Windows' paths, which the make in WSL cannot read
    verilator --cc --exe --main --timing --no-MMD -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN $F -DFLO64_SIM -I../cpu --top-module $TOP \
        --Mdir "$D" -o run "$@" > "build/vl_$N.txt" 2>&1 || { tail -20 "build/vl_$N.txt"; exit 1; }
    MSYS_NO_PATHCONV=1 wsl -- make -s -j12 -C "$D" -f V$TOP.mk VERILATOR_ROOT="$LINUX/share/verilator" OPT_FAST=-O2 OPT_SLOW=-O0 OPT_GLOBAL=-O2 \
        > "build/make_$N.txt" 2>&1 || { tail -20 "build/make_$N.txt"; exit 1; }
    ;;
run)
    echo "$@" | tr ' ' '\n' > "$D/runs.txt"
    MSYS_NO_PATHCONV=1 wsl -- xargs -a "$D/runs.txt" -P 12 -n 1 sh verilate.sh one "$N" > "build/$N.txt"
    sort "build/$N.txt" | cut -c1-290
    [ "$(grep -c '; 0 wrong' "build/$N.txt")" = $# ] && echo "$N: all $# runs right"
    ;;
one)
    RUN=$1
    OUT=$D/$RUN.txt
    case $RUN in *l) LATE=+late;; *s) LATE=+slow=3;; *) LATE=;; esac
    set -- $(echo "$RUN" | tr -d ls | tr - ' ')
    case $N in
    blit*) timeout 300 "$D/run" +seed=$1 +batches=$2 +slow=$3 +only=${4:--1} > "$OUT" 2>&1 || echo "$RUN broken off, wrong" >> "$OUT" ;;
    hdmi*) timeout 300 "$D/run" +mode=$1 > "$OUT" 2>&1 || echo "$RUN broken off, wrong" >> "$OUT" ;;
    *) timeout 300 "$D/run" +mode=$1 +scale=$2 +seed=$3 +frames=$4 +lines=$(($5 + 1)) $LATE > "$OUT" 2>&1 || echo "$RUN broken off, wrong" >> "$OUT" ;;
    esac
    grep -m5 WRONG "$OUT"
    grep ' wrong' "$OUT"
    true
    ;;
esac
