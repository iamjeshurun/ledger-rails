FROM ruby:3.3
WORKDIR /app
COPY Gemfile* ./
RUN bundle install
COPY . .
CMD ["bundle","exec","puma","-b","tcp://0.0.0.0:3000"]
