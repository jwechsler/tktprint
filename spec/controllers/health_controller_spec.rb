require 'rails_helper'

RSpec.describe HealthController, type: :controller do
  it 'answers 200 with no login and no body' do
    get :show
    expect(response).to have_http_status(:ok)
    expect(response.body).to be_empty
  end

  it 'fails when the database cannot be read' do
    allow(Order).to receive(:exists?).and_raise(ActiveRecord::StatementInvalid)
    expect { get :show }.to raise_error(ActiveRecord::StatementInvalid)
  end
end
