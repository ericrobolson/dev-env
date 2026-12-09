install-skills:
	@if [ -z "$(path)" ]; then echo "Usage: make install-skills path=<destination>"; exit 1; fi
	cp -r skills/ $(path)/skills

install-workflows:
	@if [ -z "$(path)" ]; then echo "Usage: make install-workflows path=<destination>"; exit 1; fi
	cp -r workflows/ $(path)/workflows

.PHONY: install-wiki-writer
install-wiki-writer:
	$(MAKE) -C tools/wiki-writer deps install

# Each agents/<name>.md becomes a Claude Code, OpenCode, and Codex subagent in the
# directory you call make from (make -C ~/dev/dev-env install-agents keeps it,
# since $(PWD) is the caller's), or in path= when given.
.PHONY: install-agents
install-agents:
	bin/install-agents.sh "$(or $(path),$(PWD))"

# Everything. Skills and workflows need a destination, so they run only with path=.
.PHONY: install
install: install-agents install-wiki-writer
	@if [ -n "$(path)" ]; then $(MAKE) install-skills install-workflows path="$(path)"; \
	else echo "Skipped skills and workflows: run make install path=<destination> to include them."; fi
