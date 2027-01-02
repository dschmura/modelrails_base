# Fork-owned: your product's routes live here. Upstream (modelrails_base)
# freezes this file after creation — add and rewrite routes freely in a fork
# without merge conflicts on config/routes.rb. See /docs/developer/forking.

# A page is its template, its name here and its name in PagesController::PAGES.
# privacy is only for page_path(:privacy): the privacy policy, drawn earlier, answers that address.
root to: "pages#show", defaults: { id: "home" }
resources :pages, only: :show, path: "", constraints: { id: /about|privacy|contact/ }
