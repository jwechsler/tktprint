require 'rails_helper'

RSpec.describe CreditLines do
  BOX_WIDTH = 760
  ROOMY = 350

  def lines_for(credit_1, credit_2 = nil, max_height: ROOMY)
    order = FactoryBot.build(:order, credit_1: credit_1, credit_2: credit_2)
    CreditLines.for(order, max_width: BOX_WIDTH, max_height: max_height)
  end

  it 'keeps a short credit on one line' do
    expect(lines_for('Directed by Jeremy Wechsler').map(&:text)).to eq(['Directed by Jeremy Wechsler'])
  end

  it 'continues a credit too wide for the box on the next line, breaking between words' do
    lines = lines_for('Music and Lyrics by David Yazbek, Erik Della Penna and a Very Long List of Other Writers')
    expect(lines.map(&:text)).to eq(['Music and Lyrics by David Yazbek, Erik Della Penna and a', 'Very Long List of Other Writers'])
    expect(lines.map { |line| VerdanaMetrics.width_in_dots(line.text, line.point_size) }).to all(be <= BOX_WIDTH)
  end

  it 'keeps each credit on its own line' do
    lines = lines_for('Music and Lyrics by David Yazbek and Erik Della Penna', 'Book by Itamar Moses')
    expect(lines.map(&:text)).to eq(['Music and Lyrics by David Yazbek and Erik Della Penna', 'Book by Itamar Moses'])
  end

  it 'keeps line breaks inside a credit' do
    lines = lines_for("Book by Itamar Moses\nDirected by Jeremy Wechsler\r\nMusic by David Yazbek")
    expect(lines.map(&:text)).to eq(['Book by Itamar Moses', 'Directed by Jeremy Wechsler', 'Music by David Yazbek'])
  end

  it 'prints every credit line at 6pt' do
    lines = lines_for('Music and Lyrics by David Yazbek and Erik Della Penna', 'Book by Itamar Moses')
    expect(lines.map(&:point_size)).to eq([6, 6])
  end

  it 'cuts off after line three' do
    lines = lines_for("Book by Itamar Moses\nDirected by Jeremy Wechsler", "Music by David Yazbek\nLyrics by Erik Della Penna")
    expect(lines.map(&:text)).to eq(['Book by Itamar Moses', 'Directed by Jeremy Wechsler', 'Music by David Yazbek'])
  end

  it 'drops lines that do not fit the height left in the box' do
    lines = lines_for('Book by Itamar Moses', "Directed by Jeremy Wechsler\nMusic by David Yazbek", max_height: 100)
    expect(lines.map(&:text)).to eq(['Book by Itamar Moses', 'Directed by Jeremy Wechsler'])
  end

  it 'leaves a single word wider than the box whole' do
    word = 'W' * 80
    expect(lines_for("by #{word}").map(&:text)).to eq(['by', word])
  end

  it 'is empty when the order has no credits' do
    expect(lines_for(nil, " \n ")).to be_empty
  end
end
