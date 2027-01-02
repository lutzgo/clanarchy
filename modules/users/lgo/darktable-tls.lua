-- Certificate checks for luasec, which darktable's Lua scripts (immich.lua)
-- reach the network through. luasec's ssl.https defaults to verify = "none"
-- and never compares the certificate with the host name; immich.lua passes
-- no TLS options, so without this its API key would go to whoever answers.
--
-- 1. every ssl.wrap verifies the chain against the system CA bundle;
-- 2. the host given to sni() must match a subjectAltName DNS entry (one
--    leading "*." label allowed) once the handshake is done.
--
-- Patches the method table every luasec connection shares, so it must run
-- before the first request, and it covers any script in this Lua state.
local ssl = require "ssl"

local CAFILE = "/etc/ssl/certs/ca-certificates.crt"

local function host_matches(host, cert)
  host = host:lower()
  local ext = cert:extensions()
  local san = ext and ext["2.5.29.17"]
  for _, name in ipairs(san and san.dNSName or {}) do
    name = name:lower()
    if name == host then return true end
    local suffix = name:match("^%*(%..+)$")
    if suffix and #host > #suffix and host:sub(-#suffix) == suffix
       and not host:sub(1, -#suffix - 1):find(".", 1, true) then
      return true
    end
  end
  return false
end

local wrap = ssl.wrap
ssl.wrap = function(sock, params)
  local p = {}
  for k, v in pairs(params or {}) do p[k] = v end
  p.verify = {"peer", "fail_if_no_peer_cert"}
  p.cafile = CAFILE
  return wrap(sock, p)
end

local hosts = setmetatable({}, {__mode = "k"})
local probe = ssl.wrap(require("socket").tcp(), {mode = "client", protocol = "any"})
local methods = getmetatable(probe).__index
probe:close()

local sni, dohandshake = methods.sni, methods.dohandshake
methods.sni = function(self, host, ...)
  hosts[self] = host
  return sni(self, host, ...)
end
methods.dohandshake = function(self, ...)
  local ok, err = dohandshake(self, ...)
  if not ok then return ok, err end
  local host = hosts[self]
  local cert = self:getpeercertificate()
  if not host or not cert or not host_matches(host, cert) then
    self:close()
    return nil, "certificate does not match host " .. tostring(host)
  end
  return ok, err
end
