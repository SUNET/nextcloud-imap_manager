
# SPDX-FileCopyrightText: Bernhard Posselt <dev@bernhard-posselt.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

# Generic Makefile for building and packaging a Nextcloud app which uses npm and
# Composer.
#
# Dependencies:
# * make
# * which
# * curl: used if phpunit and composer are not installed to fetch them from the web
# * tar: for building the archive
# * npm: for building and testing everything JS
#
# If no composer.json is in the app root directory, the Composer step
# will be skipped. The same goes for the package.json which can be located in
# the app root or the js/ directory.
#
# The npm command by launches the npm build script:
#
#    npm run build
#
# The npm test command launches the npm test script:
#
#    npm run test
#
# The idea behind this is to be completely testing and build tool agnostic. All
# build tools and additional package managers should be installed locally in
# your project, since this won't pollute people's global namespace.
#
# The following npm scripts in your package.json install and update the bower
# and npm dependencies and use gulp as build system (notice how everything is
# run from the node_modules folder):
#
#    "scripts": {
#        "test": "node node_modules/gulp-cli/bin/gulp.js karma",
#        "prebuild": "npm install && node_modules/bower/bin/bower install && node_modules/bower/bin/bower update",
#        "build": "node node_modules/gulp-cli/bin/gulp.js"
#    },
app_name=imap_manager
get_version = $(shell  grep /version appinfo/info.xml | sed 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/')
cert_dir=$(HOME)/.nextcloud/certificates
project_dir=$(CURDIR)
build_dir=$(project_dir)/build/artifacts
build_tools_dir=$(project_dir)/build/tools
sign_dir=$(build_dir)/sign
version := $(call get_version)
composer = $(shell which composer)

all: appstore
release: appstore

.PHONY: docker_kill
docker_kill:
	docker kill nextcloud 2&> /dev/null || true
.PHONY: docker
docker: docker_kill package
	docker run --rm --detach --expose 8000 -p 8000:80 \
		--name nextcloud nextcloud:latest
	sleep 30
	docker cp $(build_dir)/$(app_name)-$(version).tar.gz nextcloud:/var/www/html/custom_apps
	docker exec -u www-data nextcloud /bin/bash -c "cd /var/www/html/custom_apps && tar -xzf $(app_name)-$(version).tar.gz && rm $(app_name)-$(version).tar.gz"
	docker exec nextcloud /bin/bash -c "chown -R www-data:www-data /var/www/html/custom_apps/$(app_name)"
	docker exec -u www-data nextcloud /bin/bash -c "/var/www/html/occ maintenance:install --admin-user='admin' --admin-pass='adminpassword'"
	docker exec -u www-data nextcloud /bin/bash -c "/var/www/html/occ app:enable $(app_name)"
	docker exec -u www-data nextcloud /bin/bash -c "/var/www/html/occ app:disable firstrunwizard"
	docker exec -u www-data nextcloud /bin/bash -c "/var/www/html/occ log:manage --level 0"
	firefox -new-tab http://127.0.0.1:8000/settings/user/connected-accounts

sign: docker_kill package
	docker run --rm --volume $(cert_dir):/certificates --detach --name nextcloud nextcloud:latest
	sleep 10
	docker exec -u www-data nextcloud /bin/bash -c "mkdir -p /var/www/html/custom_apps"
	docker cp $(build_dir)/$(app_name)-$(version).tar.gz nextcloud:/var/www/html/custom_apps
	docker exec -u www-data nextcloud /bin/bash -c "cd /var/www/html/custom_apps && tar -xzf $(app_name)-$(version).tar.gz && rm $(app_name)-$(version).tar.gz"
	docker exec -u www-data nextcloud /bin/bash -c "php /var/www/html/occ integrity:sign-app --certificate /certificates/$(app_name).crt --privateKey /certificates/$(app_name).key --path /var/www/html/custom_apps/$(app_name)"
	sleep 3
	docker kill nextcloud
	openssl dgst -sha512 -sign $(cert_dir)/$(app_name).key $(build_dir)/$(app_name)-$(version).tar.gz | openssl base64

appstore: sign

clean:
	rm -rf $(build_dir)

package: clean build
	mkdir -p $(sign_dir)
	rsync -a \
	--exclude='.*' \
	--exclude='*.md' \
	--exclude='*.map' \
	--exclude='*.log' \
	--exclude='/build' \
	--exclude='/docs' \
	--exclude='/tests' \
	--exclude='/node_modules' \
	--exclude='/vendor' \
	--exclude='/src' \
	--exclude='/screenshots' \
	--exclude='/translationfiles' \
	--exclude='/Makefile' \
	--exclude='/composer.json' \
	--exclude='/composer.lock' \
	--exclude='/package*.json' \
	--exclude='/webpack.js' \
	--exclude='/eslint.config.mjs' \
	--exclude='/stylelint.config.js' \
	--exclude='/jsconfig.json' \
	--exclude='/renovate.json' \
	--exclude='/publiccode.yml' \
	$(project_dir)/ $(sign_dir)/$(app_name)
	tar -czf $(build_dir)/$(app_name)-$(version).tar.gz \
		-C $(sign_dir) $(app_name)


# Fetches the PHP and JS dependencies and compiles the JS. If no composer.json
# is present, the composer step is skipped, if no package.json or js/package.json
# is present, the npm step is skipped
.PHONY: build
build:
ifneq (,$(wildcard $(project_dir)/composer.json))
	make composer
endif
ifneq (,$(wildcard $(project_dir)/package.json))
	make npm
endif
ifneq (,$(wildcard $(project_dir)/js/package.json))
	make npm
endif

# Installs and updates the composer dependencies. If composer is not installed
# a copy is fetched from the web
.PHONY: composer
composer:
ifeq (, $(composer))
	@echo "No composer command available, downloading a copy from the web"
	mkdir -p $(build_tools_dir)
	curl -sS https://getcomposer.org/installer | php
	mv composer.phar $(build_tools_dir)
	cd $(project_dir) && php $(build_tools_dir)/composer.phar install --prefer-dist
else
	cd $(project_dir) && composer install --prefer-dist
endif

# Installs npm dependencies
.PHONY: npm
npm:
	cd $(project_dir) && npm install
	cd $(project_dir) && npm run build

# Same as clean but also removes dependencies installed by composer, bower and
# npm
.PHONY: distclean
distclean: clean
	rm -rf $(project_dir)/vendor
	rm -rf $(project_dir)/node_modules

.PHONY: test
test: composer
	$(project_dir)/vendor/phpunit/phpunit/phpunit -c $(project_dir)/phpunit.xml
	$(project_dir)/vendor/phpunit/phpunit/phpunit -c $(project_dir)/phpunit.integration.xml
.PHONY: lint
lint: composer
	$(project_dir)/vendor/bin/php-cs-fixer fix --dry-run --diff

.PHONY: hooks
hooks:
	git config core.hooksPath .githooks
	@echo "Git hooks enabled (core.hooksPath = .githooks)."

.PHONY: dev
dev: distclean composer npm hooks
