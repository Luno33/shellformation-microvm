SHELLFORMATION_DATA ?= $(HOME)/.shellformation
IMAGES_DIR ?= $(SHELLFORMATION_DATA)/images

.PHONY: nuke nuke-images test icons

nuke: ## Delete the shellformation data folder in the home directory
	@if [ -d "$(SHELLFORMATION_DATA)" ]; then \
		rm -rf "$(SHELLFORMATION_DATA)"; \
		echo "Removed $(SHELLFORMATION_DATA)"; \
	else \
		echo "Nothing to remove: $(SHELLFORMATION_DATA) does not exist"; \
	fi

nuke-images: ## Delete only the images folder, keeping configs and the VM key
	@if [ -d "$(IMAGES_DIR)" ]; then \
		rm -rf "$(IMAGES_DIR)"; \
		echo "Removed $(IMAGES_DIR)"; \
	else \
		echo "Nothing to remove: $(IMAGES_DIR) does not exist"; \
	fi

test: ## Run the end-to-end release check (needs QEMU/KVM and network, several minutes)
	@test/e2e.sh

icons: ## Regenerate assets/logo/dist/*.svg from logo-dark.svg and logo-light.svg
	@assets/logo/generate-icons.sh
