# Everything runs in Docker; nothing is installed on the host.
BASE    ?= debian:12
IMAGE   := infrafence-da-test:$(subst :,,$(subst .,,$(BASE)))
SHOTS   ?= docs/screenshots

.PHONY: image test install-test packages screenshots all

image:
	docker build -q --build-arg BASE=$(BASE) -t $(IMAGE) -f dev/Dockerfile.test . >/dev/null

# Unit, controller and rendering tests, as root and as an unprivileged user.
test: image
	docker run --rm -v "$(CURDIR)":/src/directadmin:ro $(IMAGE) prove -r t
	docker run --rm --user 1000:1000 -v "$(CURDIR)":/src/directadmin:ro $(IMAGE) prove -r t

# install.sh, uninstall.sh, the pages, the gate and the wrapper on a fake
# DirectAdmin tree: Debian 12, Ubuntu 24.04, AlmaLinux 8, 9, 10.
install-test:
	sh test/install-test.sh

packages:
	sh packaging/build.sh

screenshots:
	tmp=$$(mktemp -d) && sh dev/screenshots.sh "$$tmp" en && mkdir -p $(SHOTS) && cp "$$tmp"/png/*.png $(SHOTS)/ && rm -rf "$$tmp"

all: test install-test packages
