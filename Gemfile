# frozen_string_literal: true

source "https://rubygems.org"

group :development, :test do
  gem "rspec", "~> 3.13"
  gem "rack-test", "~> 2.2"
end

# Fetching, caching and player matching live in the library (ADR 0002).
gem "sports_ingest", github: "BryceARich/sports_ingest", branch: "main"

# The local app (ADR 0020): Roda with ERB views, served by Puma on 127.0.0.1.
gem "roda", "~> 3.0"
gem "tilt", "~> 2.4"
gem "erubi", "~> 1.13"
gem "puma", "~> 7.0"
gem "rackup", "~> 2.2"
