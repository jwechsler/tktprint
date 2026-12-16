require 'rails_helper'

RSpec.describe VerdanaMetrics do
  it 'measures text in printer dots at the given point size' do
    # 'i' is 562 of 2048 units; 72pt is a 300-dot em
    expect(VerdanaMetrics.width_in_dots('ii', 72)).to be_within(0.01).of(2 * 562 * 300 / 2048.0)
  end

  it 'scales with the point size' do
    expect(VerdanaMetrics.width_in_dots('Book by', 8)).to be_within(0.01).of(VerdanaMetrics.width_in_dots('Book by', 6) * 8 / 6.0)
  end

  it 'measures accented characters of code page 1252' do
    expect(VerdanaMetrics.width_in_dots('é', 8)).to eq(VerdanaMetrics.width_in_dots('e', 8))
  end

  it 'measures a character the printer cannot print as the ? it becomes' do
    expect(VerdanaMetrics.width_in_dots('東', 8)).to eq(VerdanaMetrics.width_in_dots('?', 8))
  end

  it 'is zero for no text' do
    expect(VerdanaMetrics.width_in_dots(nil, 8)).to eq(0)
  end
end
