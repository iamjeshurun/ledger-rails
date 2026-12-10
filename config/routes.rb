Rails.application.routes.draw do
  namespace :api do
    resources :operations, only: %i[create show]
  end
end
