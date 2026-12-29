import Config

if System.get_env("LOGGER_APP_LEVEL") == "warning" do
  config :logger, level: :warning
end
