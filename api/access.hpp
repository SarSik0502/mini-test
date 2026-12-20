#pragma once

#include <httplib.h>
#include <nlohmann/json.hpp>
#include <string>

struct ApiError {
    int status;
    nlohmann::json detail;
};

struct Account {
    std::string id;
    std::string login;
    std::string role;
};

Account RequireAccount(const httplib::Request& request, const std::string& role = "");
void RegisterAccess(httplib::Server& server);
