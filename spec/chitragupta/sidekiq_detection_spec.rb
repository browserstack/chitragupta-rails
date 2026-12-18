require "logger"
require "chitragupta"

RSpec.describe "Optional Sidekiq integration" do
  it "returns false when Sidekiq is not loaded" do
    hide_const("Sidekiq")

    expect(Chitragupta::Util.called_as_sidekiq?).to eq(false)
  end

  it "returns false when Sidekiq is loaded in a client process" do
    stub_const("Sidekiq", Module.new)
    allow(Sidekiq).to receive(:server?).and_return(false)

    expect(Chitragupta::Util.called_as_sidekiq?).to eq(false)
  end

  it "returns true when Sidekiq identifies a worker process" do
    stub_const("Sidekiq", Module.new)
    allow(Sidekiq).to receive(:server?).and_return(true)

    expect(Chitragupta::Util.called_as_sidekiq?).to eq(true)
  end

  it "allows applications without Sidekiq to configure logging" do
    hide_const("Sidekiq")
    allow(Chitragupta::Util).to receive(:called_as_rails_server?).and_return(false)
    allow(Chitragupta::Util).to receive(:called_as_rake?).and_return(false)
    app = Module.new
    app.const_set(:Application, Class.new)
    expect(app::Application).to receive(:configure)

    Chitragupta.setup_application_logger(app)
  end
end
