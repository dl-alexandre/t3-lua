-- The Rex integration is opt-in, even when running inside Rex.
return {
  VERSION = "0.2.0",
  HTTP = require("t3.http"),
  Thread = require("t3.thread"),
  json = require("t3.json"),
}
