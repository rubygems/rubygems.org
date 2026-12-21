Contribution Guidelines
=======================

Want to get started working on RubyGems.org? Start here!

How To Contribute
-----------------

* Follow the steps described in [Development Setup](#development-setup)
* Create a topic branch: `git checkout -b awesome_feature`
* Commit your changes
* Keep up to date: `git fetch && git rebase origin/master`

Once you’re ready:

* Fork the project on GitHub
* Add your repository as a remote: `git remote add your_remote your_repo`
* Push up your branch: `git push your_remote awesome_feature`
* Create a Pull Request for the topic branch, asking for review.

If you’re looking for things to hack on, please check
[GitHub Issues](https://github.com/rubygems/rubygems.org/issues). If you’ve
found bugs or have feature ideas, use [GitHub Discussions](https://github.com/rubygems/rubygems.org/discussions).

Acceptance
----------

**Contributions WILL NOT be accepted without tests.**

If you haven't tested before, start reading up in the `test/` directory to see
what's going on. If you've got good links regarding TDD or testing in general
feel free to add them here!

Branching
---------

For your own development, use the topic branches. Basically, cut each
feature into its own branch and send pull requests based off those.

The master branch is the main production branch. **Always** should be
fast-forwardable.

Development Setup
-----------------

This page is for setting up Rubygems on a local development machine to
contribute patches/fixes/awesome stuff. **If you need to host your own
gem server, please consider checking out
[Gemstash](https://github.com/bundler/gemstash). It's designed to
provide pass-through caching for RubyGems.org, as well as host private
gems for your organization..**

### Getting the code

Clone the repo: `git clone https://github.com/rubygems/rubygems.org.git`
Move to the newly cloned repository directory: `cd rubygems.org`

### Setting up the environment

Rubygems.org is a Ruby on Rails application.
The app depends on OpenSearch, Memcached, and PostgreSQL.
Google Chrome is used for tests.

Setup the development environment using one of the approaches below.

#### Environment (Docker)

There is a `docker-compose.yml` file inside the project that easily lets you spin up
postgresql, memcached & elasticsearch.

Note: Docker compose does not run the rubygems.org application itself.

* Install Docker. See instructions at https://docs.docker.com/get-docker/
* run `docker compose up` to start the required services.

Follow the instructions below on how to install Bundler and setup the database.

#### Environment (mise + Docker)

If you use [mise](https://mise.jdx.dev) and Docker, these tasks cover the common steps.
mise installs the Ruby version from `.ruby-version`.

    mise install                 # install Ruby
    mise run services            # start db, cache and search with Docker Compose and wait until healthy
    mise run setup               # start services, then run bin/setup (safe to rerun)
    mise run test                # run Rails tests, excluding system tests
    mise run test test/unit/erb_safety_test.rb   # run a single test file
    mise run test:all            # run all Rails tests, including system tests

#### Environment (DevContainer)

If you want to run Ruby, Rails, and the test suite inside Docker instead of your host machine,
you can use this repository's DevContainer configuration.

* Install Docker. See instructions at https://docs.docker.com/get-docker/
* Install Visual Studio Code and the "Dev Containers" extension.
* Open this repository in VS Code and run "Dev Containers: Reopen in Container".
* Wait for the container setup to complete (`bin/setup` runs automatically).
* Run tests from a terminal in the container, for example: `bin/rails test:all`

#### Environment (OS X)

* Install OpenSearch:

  * Pull OpenSearch `3.7.0` : `docker pull opensearchproject/opensearch:3.7.0`
  * Running OpenSearch from the command line:

  ```
  docker run -p 9200:9200 -e "discovery.type=single-node" -e "DISABLE_SECURITY_PLUGIN=true" -e "OPENSEARCH_JAVA_OPTS=-Xms512m -Xmx512m" opensearchproject/opensearch:3.7.0
  ```

  * Note that `-e "DISABLE_SECURITY_PLUGIN=true"` disables authentication.

* Install PostgreSQL (>= 14.x): `brew install postgresql`
  * Setup information: `brew info postgresql`
* Install memcached: `brew install memcached`
  * Show all memcached options: `memcached -h`
* Install Google-Chrome: `brew install google-chrome --cask`

#### Environment (Linux - Debian/Ubuntu)

* Install OpenSearch (see the docker installation instructions above):
  * Pull OpenSearch `3.7.0` : `docker pull opensearchproject/opensearch:3.7.0`
  * Running OpenSearch from the command line:
  ```
  docker run -p 9200:9200 -e "discovery.type=single-node" -e "DISABLE_SECURITY_PLUGIN=true" -e "OPENSEARCH_JAVA_OPTS=-Xms512m -Xmx512m" opensearchproject/opensearch:3.7.0
  ```
* Install PostgreSQL: `apt-get install postgresql postgresql-server-dev-all`
  * Help to setup database <https://wiki.debian.org/PostgreSql>
* Install memcached: `apt-get install memcached`
  * Show all memcached options: `memcached -h`
* Install Google-Chrome:
  * Download latest stable: `wget https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb`
  * Install chrome: `sudo dpkg -i google-chrome-stable_current_amd64.deb`

### Installing ruby, gem dependencies, and setting up the database

* Use Ruby 4.0.x
  * See: [Ruby install instructions](https://www.ruby-lang.org/en/downloads/).
  * `.ruby-version` is present and can be used.
* Use Rubygems 3.6.x
* Install bundler:
  `gem install bundler`
* Install dependencies and setup the database:
  `./bin/setup`
* Set up search indexes:
    `bundle exec rake searchkick:reindex CLASS=Rubygem`

### Running tests

Make sure that the tests run successfully before making changes.

* Depending on how you setup your environment, run `docker compose up` or
  ensure opensearch, memcached, and postgres are running.
* Run the tests: `bin/rails test:all`
* See also: [Ruby on Rails testing documentation](https://guides.rubyonrails.org/testing.html).

#### Testing OmniAuth GitHub sign-in

`test/integration/oauth_test.rb` uses `OmniAuth.config.test_mode` and stubs the GraphQL org check in `GitHubOAuthable#fetch_admin_user_info`. To exercise the real redirect/callback HTTP flow locally without registering a GitHub OAuth app, point `omniauth-github` at Mockatoo in development and test only:

```ruby
# config/initializers/omniauth.rb
key, secret, client_options = ENV["GITHUB_KEY"], ENV["GITHUB_SECRET"], {}
if Rails.env.development? || Rails.env.test?
  key, secret = "mockatoo", "mockatoo-secret"
  client_options = {
    site: "https://app.mockatoo.globalunderdog.com/github/api/v3",
    authorize_url: "https://app.mockatoo.globalunderdog.com/github/login/oauth/authorize",
    token_url: "https://app.mockatoo.globalunderdog.com/github/login/oauth/access_token"
  }
end
provider :github, key, secret, client_options: client_options
```

See the [Rails guide](https://mockatoo.globalunderdog.com/docs/rails) and the [example app](https://github.com/mockatoo/examples/tree/main/omniauth-rails).

### Running the application

* Depending on how you setup your environment, run `docker compose up` or
  ensure opensearch, memcached, and postgres are running.
* Start the application: `bin/rails s`
* Visit http://localhost:3000 in your browser.

#### Confirmation emails links

* [Account confirmation email](http://localhost:3000/rails/mailers/mailer/email_confirmation)
* [A list of all email previews](http://localhost:3000/rails/mailers)

#### Formatting and Linting

We use RuboCop for Ruby and Prettier for JavaScript to enforce consistent coding styles throughout the project.
Please ensure any changes you make conform to our style standards or else the build will fail.

**Check formatting for all code:**

    bin/rubocop
    bin/prettier

**Automatically fix formatting issues:**

    rake format           # Fix both Ruby and JavaScript formatting
    rake format:ruby      # Fix Ruby formatting only (runs rubocop --fix-layout)
    rake format:js        # Fix JavaScript formatting only (runs prettier)

**Manual commands:**

For Ruby formatting:

    bundle exec rake rubocop:autocorrect

For JavaScript formatting:

    bin/prettier --write

#### Importing gems into the database

* Import gems into the database with Rake task.
    `bundle exec rake "gemcutter:import:process[vendor/cache]"`
    * _To import a small set of gems you can point the import process to any
        gems cache directory, like a very small `rvm` gemset for instance, or
	specifying `GEM_PATH/cache` instead of `vendor/cache`._
* If you need the index available then run `bundle exec rake gemcutter:index:update`.
    This primes the filesystem gem index for local use.

#### Getting the test data

* A good way to get some test data is to import from a local gem directory.
`gem env` will tell you where rubygems stores your gems. Run
`bundle exec rake "gemcutter:import:process[#{INSTALLATION_DIRECTORY}/cache]"`

* If you see "Processing 0 gems" you’ve probably specified the wrong
directory. The proper directory will be full of .gem files.

#### Getting the data dumps
* You can use rubygems.org data [dumps](https://rubygems.org/pages/data) to test the
application in a development environment, especially for performance-related issues.
* To load the main database dump into Postgres, use the `script/load-pg-dump` script. e.g.

    ``` bash
    $ ./script/load-pg-dump -d rubygems_development ~/Downloads/public_postgresql.tar
    ```

#### Pushing gems

* In order to push a gem to your local installation use a command like
    the following:

    ``` bash
    RUBYGEMS_HOST=http://localhost:3000 gem push hola-0.0.3.gem
    ```

#### Developing with dev secrets

If you're a member of the RubyGems.org team and have access to development secrets in the shared 1Password,
you can automatically use those secrets by installing the [1Password CLI](https://developer.1password.com/docs/cli)
and prefixing your commands with `script/dev`.

For example, running `script/dev bin/rails s` will launch the development server with development secrets set in
the environment.

#### Running with local RSTUF

There is experimental [RSTUF](https://repository-service-tuf.readthedocs.io/en/stable/) support in RubyGems.org. When `RSTUF_API_URL` environment variable is set, RSTUF functionality is enabled. Easiest way to setup RSTUF locally is to follow [official docker guide](https://repository-service-tuf.readthedocs.io/en/latest/guide/deployment/guide/docker.html). It starts RSTUF API available at `http://localhost:80` by default and app can be locally started using following command.

```bash
RSTUF_API_URL="http://localhost:80" bin/rails s
```

---

When everything is set up, start the web server with `rails server` and browse to
[localhost:3000](http://localhost:3000)!

Database Layout
---------------

Courtesy of [Rails ERD](https://voormedia.github.io/rails-erd/)

    bin/rails gen_erd

Locales
-------

You can add the translations in `config/locales/en.yml` then use `bin/fill-locales` to fill the other locales with `nil` values for your translations.
