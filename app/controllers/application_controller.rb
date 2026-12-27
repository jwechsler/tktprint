class ApplicationController < ActionController::API
  include ActionController::HttpAuthentication::Basic::ControllerMethods
  
  protected
  def authorize
    authenticate_or_request_with_http_basic do |username, password|
      username == $XML_AUTHORIZATION['username'] && password == $XML_AUTHORIZATION['password']
    end
  end
end
