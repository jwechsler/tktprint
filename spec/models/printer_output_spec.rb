require 'rails_helper'
require_relative '../support/fake_boca'

RSpec::Matchers.define_negated_matcher :not_include, :include

# What a patron and the box office read on the printed ticket and receipt
RSpec.describe Printer, 'output' do
  include PrintedText

  let(:printer) { Printer.new('localhost', 9100) }
  let(:order) do
    FactoryBot.create(:order, remote_id: 123_456, first_name: 'Jane', last_name: 'Doe', title: 'Dead Outlaw',
                              venue: 'Theater 1', theater: 'Example Players', performance_code: 'DEAD1114',
                              patron_code: 'P77', performance_date: '2026-11-14',
                              performance_time: '2000-01-01T19:30:00.000+00:00')
  end

  def ticket_fgl(attributes = {})
    ticket = order.tickets.build({ seat: 'C12', ticket_class: 'ADULT' }.merge(attributes))
    printer.print_ticket(ticket)
    printer.instance_variable_get(:@buffer)
  end

  def ticket_text(attributes = {})
    printed_text(ticket_fgl(attributes))
  end

  def receipt_text
    printed_text(printer.receipt_fgl(order.reload))
  end

  describe 'ticket' do
    it 'prints the show, presenter, venue, date and time' do
      expect(ticket_text).to include('Dead Outlaw', 'Example Players', 'Theater 1', 'Saturday November 14, 2026 7:30 PM')
    end

    it 'prints a single-digit day and hour' do
      order.update!(performance_date: '2026-11-07', performance_time: '2000-01-01T14:00:00.000+00:00')
      expect(ticket_text.grep(/Saturday/)).to eq(['Saturday November  7, 2026 2:00 PM'])
    end

    it 'prints the seat, large and in the seating line, for reserved seating' do
      expect(ticket_fgl).to include('<RTF6,18>C12'.b)
      expect(ticket_text).to include('RESERVED SEATING: C12')
      expect(ticket_text).not_to include(/GENERAL ADMISSION/)
    end

    ['', nil].each do |seat|
      it "prints general admission when the seat is #{seat.inspect}" do
        text = ticket_text(seat: seat)
        expect(text).to include('GENERAL ADMISSION - ADMIT ONE')
        expect(text).not_to include(/RESERVED SEATING/)
      end
    end

    it 'prints the performance code with the ticket class, and the class again on the stub' do
      expect(ticket_text).to include('DEAD1114 ADULT', 'P77 ADULT')
    end

    it 'prints the stagemgr order number on the ticket and, zero-padded, on the stub' do
      text = ticket_text
      expect(text).to include(start_with('123456:P77'), '0000123456')
    end

    it 'prints one ticket: a single print command, at the end' do
      fgl = ticket_fgl
      expect(fgl.scan('<p>').size).to eq(1)
      expect(fgl).to end_with('<p>')
    end

    it 'recalls the stored logo' do
      expect(ticket_fgl).to include('<LD1>')
    end

    it 'carries no RECEIPT or REPRINT wording the first time' do
      expect(ticket_text).not_to include(/RECEIPT|REPRINT/)
    end

    it 'says REPRINT when printed again' do
      order.update!(reprint_count: 1)
      expect(ticket_text).to include('REPRINT')
    end

    it 'prints a 13-character venue whole and shortens a longer one to 12' do
      order.venue = 'Thirteen Char'
      expect(ticket_text).to include('Thirteen Char')
      order.venue = 'Fourteen Chars'
      expect(ticket_text).to include('Fourteen Cha')
    end
  end

  describe 'ticket title' do
    def title_lines(title)
      order.title = title
      ticket_fgl.scan(/<RTF6,18><CTR800>~([^~]*)~/).flatten
    end

    it 'keeps a short title on one line' do
      expect(title_lines('Dead Outlaw')).to eq(['Dead Outlaw'])
    end

    it 'breaks a long title between words onto a second line' do
      expect(title_lines('The Curious Incident of the Dog')).to eq(['The Curious', 'Incident of the'])
    end

    it 'drops the words that do not fit on two lines' do
      expect(title_lines('The Importance of Being Earnest and Other Plays'))
        .to eq(['The Importance of', 'Being Earnest and'])
    end
  end

  describe 'receipt' do
    it 'prints the order number, patron, show, date and time' do
      expect(receipt_text).to include('ORDER #123456', 'DOE, JANE', 'Dead Outlaw', '11/14/26  7:30 PM')
    end

    it 'is marked as a receipt, and not as admission' do
      expect(receipt_text).to include('RECEIPT', 'RECEIPT ONLY')
      expect(receipt_text).not_to include(/ADMIT ONE|RESERVED SEATING/)
    end

    it 'prints each line item in capitals with its price' do
      order.line_items.create!(description: '2 x Adult', amount: 70)
      order.line_items.create!(description: 'Service fee', amount: 3.5)
      text = receipt_text
      expect(text).to include('2 X ADULT', '$ 70.00', 'SERVICE FEE', '$  3.50')
      expect(text.index('$ 70.00')).to eq(text.index('2 X ADULT') + 1)
      expect(text.index('$  3.50')).to eq(text.index('SERVICE FEE') + 1)
    end

    it 'prints refunds as negative amounts' do
      order.line_items.create!(description: 'Exchange', amount: -12.5)
      expect(receipt_text).to include('$-12.50')
    end

    it 'prints a card payment over two lines, with the amount beside the first' do
      order.payments.create!(payment_type: 'Visa ****4242', transaction_id: 'AUTH 998877', amount: 73.5)
      expect(receipt_text).to include('Visa ****4242', 'AUTH 998877', '$ 73.50')

      fgl = printer.receipt_fgl(order)
      row = ->(text) { fgl[/<RC10,(\d+)>(?:<[^>]*>)*#{Regexp.escape(text)}/, 1].to_i }
      expect(fgl).to include("<RC380,#{row.call('Visa ****4242')}><RTF4,8>$ 73.50")
      expect(row.call('AUTH 998877')).to eq(row.call('Visa ****4242') - 50)
    end

    it 'drops the "Unknown" type stored with payments received before plain names were kept as sent' do
      order.payments.create!(payment_type: 'Unknown', transaction_id: 'Membership #1234', amount: 0)
      expect(printer.receipt_fgl(order.reload)).to match(/<RC10,(\d+)>Membership #1234 *<RC380,\1>/)
      expect(receipt_text).not_to include(/Unknown/)
    end

    it 'keeps payments apart when one has no name' do
      order.payments.create!(payment_type: '', transaction_id: nil, amount: 1)
      order.payments.create!(payment_type: 'Cash', transaction_id: nil, amount: 2)
      rows = printer.receipt_fgl(order.reload).scan(/<RC380,(\d+)>/).flatten.map(&:to_i)
      expect(rows.first - rows.last).to eq(50)
    end

    it 'shortens a long payment line to 30 characters' do
      order.payments.create!(payment_type: 'A' * 40, transaction_id: 'X', amount: 1)
      expect(receipt_text).to include('A' * 30)
      expect(receipt_text).not_to include(/A{31}/)
    end

    it 'prints without line items or payments, as for a free order' do
      expect(receipt_text).to include('ORDER #123456', 'RECEIPT ONLY')
      expect(receipt_text).not_to include(/\$/)
    end
  end

  describe '#print_order over the network' do
    let(:boca) { FakeBoca.new }
    let(:network_printer) { Printer.new(FakeBoca::ADDRESS, boca.port) }

    # sleep returns a truthy number, and print_order's result depends on it
    before { allow_any_instance_of(Printer).to receive(:sleep).and_return(1) }
    after { boca.close }

    it 'sends every ticket in the order received, then one receipt, on one connection' do
      # stagemgr decides the seat order; it is not alphabetical here on purpose
      %w[Z9 AA1 B10 B2].each { |seat| order.tickets.create!(seat: seat, ticket_class: 'ADULT') }

      expect(network_printer.print_order(order.reload)).to be_truthy

      text = printed_text(boca.next_job)
      expect(text.grep(/RESERVED/)).to eq(%w[Z9 AA1 B10 B2].map { |seat| "RESERVED SEATING: #{seat}" })
      expect(text.count('RECEIPT ONLY')).to eq(1)
      expect(text.index('RECEIPT ONLY')).to be > text.rindex('RESERVED SEATING: B2')
      expect(boca).to be_idle
    end

    it 'sends every byte intact, though it writes in 256-byte pieces' do
      order.update!(flags: %w[star], last_name: 'Muñoz')
      network_printer.print_order(order)
      expect(boca.next_job).to eq(printer.receipt_fgl(order))
    end

    it 'does not repeat an order when the same printer prints the next one' do
      other = FactoryBot.create(:order, last_name: 'Second')
      network_printer.print_order(order)
      network_printer.print_order(other)

      boca.next_job
      expect(printed_text(boca.next_job)).to include(/SECOND/).and(not_include(/DOE/))
    end

    it 'raises when the printer refuses the connection, so the caller can record it' do
      closed_port = TCPServer.open(FakeBoca::ADDRESS, 0) { |server| server.addr[1] }
      expect { Printer.new(FakeBoca::ADDRESS, closed_port).print_order(order) }.to raise_error(Errno::ECONNREFUSED)
    end

    it 'sends nothing while the logo is loading' do
      Printer.block_printing_for_logo_load!
      expect(TCPSocket).not_to receive(:open)
      expect(network_printer.print_order(order)).to be(false)
    ensure
      Printer.unblock_printing!
    end

    it 'reports success without opening a socket when the address is localhost' do
      expect(TCPSocket).not_to receive(:open)
      expect(printer.print_order(order)).to be(true)
    end
  end
end
