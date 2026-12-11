set -e; cd /w; . venv/bin/activate; python v2cfg.py
python -m microwakeword.model_train_eval --training_config=training_v2.yaml --train 1 --restore_checkpoint 1 --test_tf_nonstreaming 0 --test_tflite_nonstreaming 0 --test_tflite_nonstreaming_quantized 0 --test_tflite_streaming 0 --test_tflite_streaming_quantized 1 --use_weights best_weights mixednet --pointwise_filters "64,64,64,64" --repeat_in_block "1, 1, 1, 1" --mixconv_kernel_sizes "[5], [7,11], [9,15], [23]" --residual_connection "0,0,0,0" --first_conv_filters 32 --first_conv_kernel_size 5 --stride 3
cp trained_models/hallo_ernst_v2/tflite_stream_state_internal_quant/stream_state_internal_quant.tflite out/hallo_ernst_v2.tflite
echo "== finished v2"
