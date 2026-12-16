.PHONY: lint
lint: ## yamllint on everything
	yamllint --strict .
