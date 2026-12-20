export VAGRANT_VAGRANTFILE := Vagrantfile.dev
export VAGRANT_DEFAULT_PROVIDER := docker

CONTAINER := quicknotes_dev
PORT      := 18080

.DEFAULT_GOAL := help
.PHONY: help up halt destroy reset provision ssh ssh-config status logs port verify

help: ## Show all commands
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-10s %s\n", $$1, $$2}'

up: ## Create and start the dev VM
	vagrant up --provider=docker

halt: ## Stop the container (keeps it)
	vagrant halt

destroy: ## Delete the VM and any leftover container
	-vagrant destroy -f
	-docker rm -f $(CONTAINER)

reset: destroy up ## Full rebuild from scratch

provision: ## Re-run the Go install script
	vagrant provision

ssh: ## Shell into the VM
	vagrant ssh

ssh-config: ## SSH Configuration
	vagrant ssh-config

status: ## Show Vagrant and Docker state
	vagrant status
	docker ps -a --filter name=$(CONTAINER)

logs: ## Tail container logs
	docker logs -f $(CONTAINER)

port: ## Show port mapping
	docker port $(CONTAINER)

verify: ## Check localhost-only binding and app response
	@docker port $(CONTAINER) | grep -q "127.0.0.1:$(PORT)" \
		&& echo "✅ Bound to 127.0.0.1:$(PORT)" \
		|| (echo "❌ Not bound to localhost" && exit 1)
	@curl -fsS http://127.0.0.1:$(PORT) >/dev/null \
		&& echo "✅ App responding" \
		|| echo "⚠️  App not answering yet (is it running on 0.0.0.0:8080?)"