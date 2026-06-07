OC_DATA ?= $(HOME)/.opencode-config
OC_IMAGES ?= $(OC_DATA)/images

.PHONY: nuke nuke-images

nuke: ## Delete the opencode data folder in the home directory
	@if [ -d "$(OC_DATA)" ]; then \
		rm -rf "$(OC_DATA)"; \
		echo "Removed $(OC_DATA)"; \
	else \
		echo "Nothing to remove: $(OC_DATA) does not exist"; \
	fi

nuke-images: ## Delete only the images folder, keeping configs and the VM key
	@if [ -d "$(OC_IMAGES)" ]; then \
		rm -rf "$(OC_IMAGES)"; \
		echo "Removed $(OC_IMAGES)"; \
	else \
		echo "Nothing to remove: $(OC_IMAGES) does not exist"; \
	fi
