Rails.application.routes.draw do
  get "/review", to: "review_queue#index", as: :review_queue
  post "/review/import", to: "review_queue#import", as: :review_import
  post "/review/decisions", to: "review_queue#decide", as: :review_decisions

  namespace :api do
    resources :operations, only: %i[create show]
  end
end
