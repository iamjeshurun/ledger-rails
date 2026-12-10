FROM ruby:3.3
WORKDIR /app
COPY Gemfile* ./
RUN bundle install
COPY . .
# Apply migrations (constraints and triggers) before serving.
CMD ["sh","-c","bin/rails db:migrate && exec bundle exec puma -b tcp://0.0.0.0:3000"]
