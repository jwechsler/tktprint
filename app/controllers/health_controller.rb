# GET /up: 200 when the app is running and can read its database. No login, so the Docker
# health check needs no password; it returns no data.
class HealthController < ApplicationController
  def show
    Order.exists?
    head :ok
  end
end
