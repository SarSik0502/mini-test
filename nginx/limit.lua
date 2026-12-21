-- One nginx worker executes this sliding window without yielding.
local limit = tonumber(os.getenv("QUIZ_REQUEST_LIMIT") or "20")
if not limit or limit < 1 or limit ~= math.floor(limit) then
    return ngx.exit(503)
end
local ip = ngx.var.remote_addr
local hits = ngx.shared.requests
local now = ngx.now()
local times = {}
for timestamp in (hits:get(ip) or ""):gmatch("[^,]+") do
    if tonumber(timestamp) > now - 60 then
        table.insert(times, timestamp)
    end
end
if #times >= limit then
    ngx.header["Retry-After"] = math.max(1, math.ceil(tonumber(times[1]) + 60 - now))
    return ngx.exit(429)
end
table.insert(times, tostring(now))
if not hits:safe_set(ip, table.concat(times, ","), 60) then
    return ngx.exit(503)
end
