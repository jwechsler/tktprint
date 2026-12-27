require 'rails_helper'
require_relative '../support/fake_boca'

# The whole job as stagemgr drives it: open a batch, send the orders, close the batch, and
# read the result. Jobs go through the real delayed_job queue; `run_worker` is the worker.
RSpec.describe 'Printing for stagemgr', type: :request do
  include PrintedText

  let(:boca) { FakeBoca.new }
  let(:credentials) { ActionController::HttpAuthentication::Basic.encode_credentials('test', 'secret') }
  let(:headers) { { 'Authorization' => credentials } }

  # The body stagemgr's TktprintPrintable#build_tktprint_payload sends
  let(:payload) do
    { last_name: 'Doe', first_name: 'Jane', performance_code: 'DEAD1114', venue: 'Theater 1',
      theater: 'Example Players', title: 'Dead Outlaw', credit_1: 'Music by A. Writer', credit_2: nil,
      patron_code: 'P77', flags: ['star'], performance_date: '2026-11-14',
      performance_time: '2000-01-01T19:30:00.000-06:00', amount: '73.5', remote_id: 123_456,
      batch_id: 'BULK_1', batch_sequence: 1,
      line_items_attributes: [{ description: '2 x Adult', amount: '70.0' }, { description: 'FRIEND', amount: 3.5 }],
      payments_attributes: [{ description: 'Visa ****4242::AUTH 998877', amount: '73.5' }],
      tickets_attributes: [{ ticket_class: 'ADULT', seat: 'Z1' }, { ticket_class: 'ADULT', seat: 'AA1' }] }
  end

  before do
    # Request specs swap in Active Job's test adapter, which never runs a job; use the app's
    [ActiveJob::Base, *ActiveJob::Base.descendants].each(&:disable_test_adapter)
    $PRINTER = [boca.config]
    allow_any_instance_of(Printer).to receive(:sleep).and_return(1)
  end

  after { boca.close }

  around do |example|
    Delayed::Worker.delay_jobs = true
    example.run
  ensure
    Delayed::Worker.delay_jobs = false
  end

  def run_worker
    Delayed::Worker.new(quiet: true).work_off
  end

  def api(verb, path, body = nil)
    public_send(verb, "/#{path}.json", params: body, headers: headers, as: :json)
    JSON.parse(response.body) if response.body.present?
  end

  def open_batch(batch_id)
    api(:post, 'print_batches', { batch_id: batch_id })
  end

  def send_order(changes = {})
    api(:post, 'orders', payload.merge(changes))
  end

  def close_batch(batch_id)
    api(:put, "print_batches/#{batch_id}/close")
    expect(response).to have_http_status(:ok)
    run_worker
  end

  describe 'sending an order' do
    it 'stores everything the ticket and receipt need and returns the tktprint id' do
      id = send_order['id']

      expect(response).to have_http_status(:ok)
      order = Order.find(id)
      expect(order).to have_attributes(last_name: 'Doe', first_name: 'Jane', title: 'Dead Outlaw', remote_id: 123_456,
                                       performance_date: Date.new(2026, 11, 14), batch_id: 'BULK_1', batch_sequence: 1,
                                       flag_names: ['star'], print_status: 'unprinted', reprint_count: 0)
      expect(order.performance_time.strftime('%H:%M')).to eq('19:30')
      expect(order.tickets.order(:id).pluck(:ticket_class, :seat)).to eq([%w[ADULT Z1], %w[ADULT AA1]])
      expect(order.line_items.order(:id).pluck(:description, :amount)).to eq([['2 x Adult', 70], ['FRIEND', 3.5]])
      expect(order.payments.pluck(:payment_type, :transaction_id, :amount))
        .to eq([['Visa ****4242', 'AUTH 998877', 73.5]])
    end

    it 'decodes HTML entities and strips tags in every text it prints' do
      id = send_order(title: 'Fizz &amp; Ginger', last_name: 'O&#39;Brien',
                      tickets_attributes: [{ ticket_class: 'S&amp;S', seat: '<b>A1</b>' }],
                      line_items_attributes: [{ description: 'Beer &amp; Wine', amount: 5 }],
                      payments_attributes: [{ description: 'Beer &amp; Wine card::1', amount: 5 }])['id']
      order = Order.find(id)
      expect(order).to have_attributes(title: 'Fizz & Ginger', last_name: "O'Brien")
      expect(order.tickets.first).to have_attributes(ticket_class: 'S&S', seat: 'A1')
      expect(order.line_items.first.description).to eq('Beer & Wine')
      expect(order.payments.first.payment_type).to eq('Beer & Wine card')
    end

    it 'does not print until the batch closes' do
      open_batch('BULK_1')
      send_order
      run_worker
      expect(boca).to be_idle
    end
  end

  describe 'a batch' do
    it 'prints its orders in sequence, whatever order they arrived in, and reports them printed' do
      open_batch('BULK_1')
      send_order(last_name: 'Second', batch_sequence: 2)
      send_order(last_name: 'First', batch_sequence: 1)
      close_batch('BULK_1')

      expect(printed_text(boca.next_job)).to include('FIRST, JANE', 'RESERVED SEATING: Z1', 'RECEIPT ONLY')
      expect(printed_text(boca.next_job)).to include('SECOND, JANE')
      expect(boca).to be_idle

      batch = api(:get, 'print_batches/BULK_1')
      expect(batch).to include('status' => 'complete', 'order_count' => 2, 'printed_count' => 2, 'error_count' => 0)
      expect(batch['orders'].map { |order| order['print_status'] }).to all(eq('printed'))
    end

    it 'prints a second batch after the first, from one worker run' do
      %w[BULK_1 BULK_2].each { |batch_id| open_batch(batch_id) }
      send_order(batch_id: 'BULK_1', last_name: 'First')
      send_order(batch_id: 'BULK_2', last_name: 'Second')
      %w[BULK_1 BULK_2].each { |batch_id| api(:put, "print_batches/#{batch_id}/close") }
      run_worker

      expect(printed_text(boca.next_job)).to include('FIRST, JANE')
      expect(printed_text(boca.next_job)).to include('SECOND, JANE')
      expect(PrintBatch.pluck(:status)).to eq(%w[complete complete])
    end

    it 'leaves the orders of other batches alone' do
      open_batch('BULK_1')
      open_batch('BULK_2')
      send_order
      other = send_order(batch_id: 'BULK_2', last_name: 'Other')['id']
      close_batch('BULK_1')

      expect(printed_text(boca.next_job)).to include('DOE, JANE')
      expect(boca).to be_idle
      expect(Order.find(other)).to be_unprinted
    end

    it 'records the reason on every order when the printer cannot be reached' do
      $PRINTER = [{ 'address' => FakeBoca::ADDRESS,
                    'port' => TCPServer.open(FakeBoca::ADDRESS, 0) { |server| server.addr[1] } }]
      open_batch('BULK_1')
      2.times { |index| send_order(batch_sequence: index + 1) }
      close_batch('BULK_1')

      batch = api(:get, 'print_batches/BULK_1')
      expect(batch).to include('status' => 'complete_with_error', 'printed_count' => 0, 'error_count' => 2)
      expect(batch['orders'].map { |order| order['print_error'] }).to all(match(/Connection refused/))
    end

    it 'prints the remaining orders when one order cannot be printed' do
      open_batch('BULK_1')
      send_order(batch_sequence: 1, last_name: 'Undated', performance_date: nil)
      send_order(batch_sequence: 2, last_name: 'Dated')
      close_batch('BULK_1')

      expect(api(:get, 'print_batches/BULK_1')).to include('status' => 'complete_with_error', 'printed_count' => 1,
                                                          'error_count' => 1)
      expect(Order.find_by(last_name: 'Undated')).to be_print_error
      expect(Order.find_by(last_name: 'Dated')).to be_printed
    end

    it 'does not print the tickets of an order that failed partway through along with the next one' do
      open_batch('BULK_1')
      id = send_order(batch_sequence: 1, last_name: 'Failed')['id']
      LineItem.where(order_id: id).update_all(description: nil) # the tickets build, the receipt does not
      send_order(batch_sequence: 2, last_name: 'Next')
      close_batch('BULK_1')

      expect(Order.find(id)).to be_print_error
      expect(boca.next_job).to be_empty # the failed order's connection
      text = printed_text(boca.next_job)
      expect(text).to include('NEXT, JANE')
      expect(text).not_to include(/FAILED/)
    end

    it 'does not print a failed order again along with the next one' do
      sent = []
      connections = 0
      allow(TCPSocket).to receive(:open) do |*, &block|
        connections += 1
        broken = connections == 1
        socket = Object.new
        socket.define_singleton_method(:write) { |data| broken ? raise(Errno::EPIPE) : sent << data }
        block.call(socket)
      end

      open_batch('BULK_1')
      send_order(batch_sequence: 1, last_name: 'Failed')
      send_order(batch_sequence: 2, last_name: 'Next')
      close_batch('BULK_1')

      expect(Order.find_by(last_name: 'Failed')).to be_print_error
      expect(Order.find_by(last_name: 'Next')).to be_printed
      expect(printed_text(sent.join)).not_to include(/FAILED/)
    end
  end

  describe 'a payment sent as a plain name' do
    let(:cash) { [{ description: 'Cash', amount: 60 }] }

    it 'prints the name beside the amount, and nothing else' do
      open_batch('BULK_1')
      send_order(payments_attributes: cash)
      close_batch('BULK_1')

      receipt = boca.next_job
      expect(receipt).to match(/<RC10,(\d+)>Cash *<RC380,\1><RTF4,8>\$ 60\.00/)
      expect(printed_text(receipt)).not_to include(/Unknown/)
    end

    it 'prints the same on a reprint' do
      id = send_order(batch_id: nil)['id']
      open_batch('REPRINT_1')
      api(:put, "orders/#{id}/reprint", payload.merge(batch_id: 'REPRINT_1', payments_attributes: cash))
      close_batch('REPRINT_1')

      text = printed_text(boca.next_job)
      expect(text[text.index('Cash') + 1]).to eq('$ 60.00')
      expect(text).not_to include(/Unknown/)
    end
  end

  describe 'reprinting' do
    let!(:order_id) { send_order(batch_id: nil)['id'] }

    def reprint(changes = {})
      open_batch('REPRINT_1')
      api(:put, "orders/#{order_id}/reprint", payload.merge(batch_id: 'REPRINT_1').merge(changes))
      expect(response).to have_http_status(:ok)
      close_batch('REPRINT_1')
    end

    it 'prints the order again, marked REPRINT, without duplicating its rows' do
      Order.find(order_id).mark_printed!
      reprint

      text = printed_text(boca.next_job)
      expect(text.count('REPRINT')).to eq(2) # one per ticket
      expect(text.count('RECEIPT ONLY')).to eq(1)
      order = Order.find(order_id)
      expect(order).to have_attributes(reprint_count: 1, print_status: 'printed')
      expect([order.tickets.count, order.line_items.count, order.payments.count]).to eq([2, 2, 1])
    end

    it 'prints the new seats, name and prices after an exchange, and none of the old ones' do
      reprint(last_name: 'Roe', tickets_attributes: [{ ticket_class: 'ADULT', seat: 'C5' }],
              line_items_attributes: [{ description: 'Exchange', amount: 10 }],
              payments_attributes: [{ description: 'MC ****1111::AUTH 5', amount: 10 }])

      text = printed_text(boca.next_job)
      expect(text).to include('ROE, JANE', 'EXCHANGE', '$ 10.00', 'MC ****1111')
      expect(text.grep(/RESERVED/)).to eq(['RESERVED SEATING: C5'])
      expect(text).not_to include(/DOE|2 X ADULT|4242/)
    end

    it 'prints an order whose first printing failed' do
      Order.find(order_id).mark_print_error!('Print error: Connection refused')
      reprint
      expect(boca.next_job).not_to be_empty
      expect(Order.find(order_id)).to be_printed
    end
  end

  describe 'printing one order directly' do
    it 'prints an order that is not in a batch' do
      id = send_order(batch_id: nil)['id']
      api(:post, "orders/#{id}/print")

      expect(response).to have_http_status(:ok)
      expect(printed_text(boca.next_job)).to include('DOE, JANE')
      expect(Order.find(id)).to be_printed
    end

    it 'answers 422 and records the error when the printer fails' do
      id = send_order(batch_id: nil)['id']
      allow(TCPSocket).to receive(:open).and_raise(Errno::EHOSTUNREACH)
      api(:post, "orders/#{id}/print")

      expect(response).to have_http_status(:unprocessable_entity)
      expect(Order.find(id).print_error).to match(/No route to host/)
    end

    it 'refuses an order whose batch is still open' do
      open_batch('BULK_1')
      id = send_order['id']
      expect(api(:post, "orders/#{id}/print")['error']).to match(/not ready \(status: pending\)/)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(boca).to be_idle
    end
  end

  describe 'authorization' do
    let!(:order) { FactoryBot.create(:order) }

    [[:get, 'orders'], [:post, 'orders'], [:get, 'orders/ID'], [:delete, 'orders/ID'], [:post, 'orders/ID/print'],
     [:put, 'orders/ID/reprint'], [:get, 'orders/ID/find_by_remote'], [:get, 'tickets'], [:post, 'print_batches'],
     [:put, 'print_batches/ID/close']].each do |verb, path|
      it "refuses #{verb.upcase} /#{path} without a login or with a wrong password" do
        url = "/#{path.sub('ID', order.id.to_s)}.json"
        wrong = ActionController::HttpAuthentication::Basic.encode_credentials('test', 'wrong')
        [{}, { 'Authorization' => wrong }].each do |bad_headers|
          expect { public_send(verb, url, headers: bad_headers, as: :json) }.not_to change(Order, :count)
          expect(response).to have_http_status(:unauthorized)
        end
        expect(boca).to be_idle
      end
    end
  end

  describe 'looking orders up' do
    it 'finds an order by its stagemgr number' do
      id = send_order['id']
      expect(api(:get, 'orders/123456/find_by_remote')['id']).to eq(id)
    end

    it 'updates an order' do
      pending 'update_attributes was removed in Rails 6.1, so PUT /orders/:id always raises'
      id = send_order['id']
      api(:put, "orders/#{id}", { title: 'New Title' })
      expect(Order.find(id).title).to eq('New Title')
    end

    it 'deletes an order with its tickets' do
      id = send_order['id']
      expect { api(:delete, "orders/#{id}") }.to change(Order, :count).by(-1).and change(Ticket, :count).by(-2)
    end
  end
end
