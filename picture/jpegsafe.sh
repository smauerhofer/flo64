# jpegsafe.sh: the model, compiled with the checks of addresses and overflows, takes jpegsafe.py's damaged files (in WSL; make safe).
gcc -g -O1 -fsanitize=address,undefined -fno-sanitize-recover=all -o build/safe/model jpegmodel.c -lm || exit 1
wrong=0
i=0
while [ $i -lt 300 ]; do
    timeout 20 build/safe/model build/safe/$i.jpg /dev/null shrink=$((i % 4)) > build/safe/$i.txt 2>&1 || { wrong=$((wrong + 1)); echo "$i WRONG"; }
    i=$((i + 1))
done
echo "jpegsafe: 300 files; $wrong wrong"
[ $wrong = 0 ]
