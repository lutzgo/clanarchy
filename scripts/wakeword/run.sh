#!/usr/bin/env bash
# "Hallo Ernst" microWakeWord training, inside python:3.11 with /w = /srv/state/wakeword-train.
# Every stage is skipped when its marker exists, so a rerun resumes.
set -euo pipefail
cd /w
. venv/bin/activate
export HF_HOME=/w/hf
stage() { [ -e ".done-$1" ] && { echo "== skip $1"; return 1; }; echo "== $(date +%T) $1"; }
mark() { touch ".done-$1"; }

if stage gen-de; then python gen.py voices pos_de 7000 pos; mark gen-de; fi

if stage gen-en; then
  ( set -e
    . venv-psg/bin/activate
    cd psg
    i=0
    for t in "hallo airnst" "hah low airnst" "hallo ernst"; do
      i=$((i+1))
      python -m piper_sample_generator "$t" --model models/en_US-libritts_r-medium.pt --max-samples 2500 \
        --batch-size 50 --length-scales 0.8 0.95 1.05 1.2 --noise-scales 0.5 0.667 0.85 \
        --noise-scale-ws 0.6 0.8 1.0 --output-dir ../pos_en/$i
      for f in ../pos_en/$i/*.wav; do mv "$f" "../pos_en/v${i}_$(basename "$f")"; done; rmdir ../pos_en/$i
    done ) || echo "!! English samples failed; continuing with German only"
  mark gen-en
fi

if stage filter; then
  python filter.py pos_de positive
  [ -d pos_en ] && python filter.py pos_en positive
  mark filter
fi
echo "positives kept: $(ls positive | wc -l)"

if stage gen-neg; then python gen.py voices hardneg 5000 neg; mark gen-neg; fi
if stage data; then python prep.py data; mark data; fi
if stage feat-pos; then python prep.py features positive positive; mark feat-pos; fi
if stage feat-neg; then python prep.py features hardneg hardneg; mark feat-neg; fi

if stage train; then
  python prep.py config
  python -m microwakeword.model_train_eval --training_config=training_parameters.yaml \
    --train 1 --restore_checkpoint 1 --test_tf_nonstreaming 0 --test_tflite_nonstreaming 0 \
    --test_tflite_nonstreaming_quantized 0 --test_tflite_streaming 0 --test_tflite_streaming_quantized 1 \
    --use_weights best_weights mixednet --pointwise_filters "64,64,64,64" --repeat_in_block "1, 1, 1, 1" \
    --mixconv_kernel_sizes '[5], [7,11], [9,15], [23]' --residual_connection "0,0,0,0" \
    --first_conv_filters 32 --first_conv_kernel_size 5 --stride 3
  mark train
fi
mkdir -p out
cp trained_models/hallo_ernst/tflite_stream_state_internal_quant/stream_state_internal_quant.tflite out/hallo_ernst.tflite
echo "== $(date +%T) finished: out/hallo_ernst.tflite"
