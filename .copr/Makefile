# COPR SRPM entry point ("make" source method), as in omedora's .copr/Makefile.
# COPR runs, per package:
#     make -f .copr/Makefile srpm outdir="<dir>" spec="<spec>"
# The package's "Spec File" picks the channel; both name the same spec
# (docs/CHANNELS_DESIGN.md, section 2):
#     omarchy-fedora-edge:  fedora/rpm/omarchy-fedora/omarchy-fedora-edge.spec  (a link)
#     omarchy-fedora:       fedora/rpm/omarchy-fedora/omarchy-fedora.spec       (stage 3)
# The mock build that follows is offline, so git and the network are used here
# only (fedora/rpm/omarchy-fedora/make-srpm.sh).

CHANNEL := $(if $(filter omarchy-fedora.spec,$(notdir $(spec))),stable,edge)
TOOLS := git python3 rpmbuild go

.PHONY: srpm
srpm:
	@for t in $(TOOLS); do command -v $$t >/dev/null || missing=1; done; \
	  python3 -c 'import yaml' 2>/dev/null || missing=1; \
	  [ -z "$$missing" ] || dnf install -y --setopt=install_weak_deps=False git-core python3 python3-pyyaml rpm-build golang >/dev/null
	GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' \
	  bash "$(dir $(lastword $(MAKEFILE_LIST)))../fedora/rpm/omarchy-fedora/make-srpm.sh" "$(CHANNEL)" "$(outdir)"
