-- The Rex integration is opt-in, even when running inside Rex.
return {
  VERSION = "0.3.0",
  RPC = require("t3.rpc"),
  HTTP = require("t3.http"),
  Thread = require("t3.thread"),
  json = require("t3.json"),
}
