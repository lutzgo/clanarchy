import yaml
c = yaml.safe_load(open("training_parameters.yaml"))
c["train_dir"] = "trained_models/hallo_ernst_v2"
c["training_steps"] = [30000, 10000]
c["learning_rates"] = [0.001, 0.0002]
c["positive_class_weight"] = [1, 1]
c["negative_class_weight"] = [20, 25]
c["time_mask_max_size"] = [5, 5]; c["time_mask_count"] = [2, 2]
c["freq_mask_max_size"] = [5, 5]; c["freq_mask_count"] = [2, 2]
yaml.dump(c, open("training_v2.yaml", "w"))
