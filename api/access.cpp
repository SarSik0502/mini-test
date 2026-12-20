#include "access.hpp"
#include "database.hpp"

#include <regex>

namespace {
using Json = nlohmann::json;
using Request = httplib::Request;
using Response = httplib::Response;

std::string Token(const Request& request) {
    std::smatch match;
    const auto cookies = request.get_header_value("Cookie");
    static const std::regex pattern(R"((?:^|;\s*)__Host-quiz=([a-f0-9]{64})(?:;|$))");
    if (!std::regex_search(cookies, match, pattern)) {
        throw ApiError{401, "Войдите в систему"};
    }
    return match[1];
}

Json Body(const Request& request) {
    auto body = Json::parse(request.body, nullptr, false);
    if (!body.is_object()) {
        throw ApiError{422, "Ожидается объект JSON"};
    }
    return body;
}

std::string Field(const Json& body, const char* key) {
    if (!body.contains(key) || !body[key].is_string()) {
        throw ApiError{422, "Заполните все поля"};
    }
    const auto value = body[key].get<std::string>();
    if (value.empty() || value.find('\0') != std::string::npos) {
        throw ApiError{422, "Проверьте поля формы"};
    }
    return value;
}

std::string Role(const Json& body) {
    const auto role = Field(body, "role");
    if (role != "student" && role != "teacher" && role != "admin") {
        throw ApiError{422, "Неизвестная роль"};
    }
    return role;
}

void SessionCookie(Response& response, const std::string& token, int seconds) {
    response.set_header("Set-Cookie", "__Host-quiz=" + token +
        "; Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=" + std::to_string(seconds));
}
}

Account RequireAccount(const Request& request, const std::string& role) {
    auto token = Token(request);
    auto result = Query(
        "SELECT a.id, a.login, a.role FROM sessions s JOIN accounts a ON a.id=s.account_id "
        "WHERE s.token_hash=digest($1,'sha256') AND expires_at>now()", {token.c_str()});
    if (PQntuples(result.get()) == 0) {
        throw ApiError{401, "Сессия истекла. Войдите снова"};
    }
    Account account{PQgetvalue(result.get(),0,0), PQgetvalue(result.get(),0,1), PQgetvalue(result.get(),0,2)};
    if (!role.empty() && account.role != role && account.role != "admin") {
        throw ApiError{403, "Недостаточно прав"};
    }
    return account;
}

void RegisterAccess(httplib::Server& server) {
    server.Post("/api/login", [](const Request& request, Response& response) {
        const auto body = Body(request);
        const auto login = Field(body, "login");
        const auto password = Field(body, "password");
        if (password.size() > 72) throw ApiError{422, "Слишком длинный пароль"};
        const auto result = Query(R"(
            WITH auth AS MATERIALIZED (
                SELECT id, role, encode(gen_random_bytes(32),'hex') AS token
                FROM accounts WHERE login=$1 AND password_hash=crypt($2,password_hash)
            ), created AS (
                INSERT INTO sessions(account_id, token_hash)
                SELECT id, digest(token,'sha256') FROM auth RETURNING account_id
            )
            SELECT role,token FROM auth JOIN created ON id=account_id
        )", {login.c_str(), password.c_str()});
        if (!PQntuples(result.get())) throw ApiError{401, "Проверьте логин и пароль"};
        SessionCookie(response, PQgetvalue(result.get(),0,1), 28800);
        response.set_content(Json{{"role",PQgetvalue(result.get(),0,0)},{"login",login}}.dump(),"application/json");
    });

    server.Get("/api/me", [](const Request& request, Response& response) {
        const auto user = RequireAccount(request);
        response.set_content(Json{{"login",user.login},{"role",user.role}}.dump(),"application/json");
    });

    server.Post("/api/logout", [](const Request& request, Response& response) {
        const auto token = Token(request);
        Query("DELETE FROM sessions WHERE token_hash=digest($1,'sha256') OR expires_at<=now() RETURNING 1",
              {token.c_str()});
        SessionCookie(response, "", 0);
        response.status = 204;
    });

    server.Get("/api/users", [](const Request& request, Response& response) {
        RequireAccount(request, "admin");
        auto result = Query("SELECT json_agg(u ORDER BY id) FROM (SELECT id, login, role FROM accounts) u");
        response.set_content(PQgetvalue(result.get(),0,0), "application/json");
    });

    server.Post("/api/users", [](const Request& request, Response& response) {
        RequireAccount(request, "admin");
        const auto body = Body(request);
        const auto login = Field(body, "login");
        const auto password = Field(body, "password");
        const auto role = Role(body);
        static const std::regex valid_login("[a-zA-Z0-9_.-]{3,48}");
        if (!std::regex_match(login,valid_login) || password.size()<12 || password.size()>72) {
            throw ApiError{422, "Логин от 3 до 48 знаков, пароль от 12 до 72 байт"};
        }
        auto result = Query("INSERT INTO accounts(login,password_hash,role) VALUES "
                            "($1,crypt($2,gen_salt('bf',11)),$3) ON CONFLICT DO NOTHING RETURNING id",
                            {login.c_str(),password.c_str(),role.c_str()});
        if (!PQntuples(result.get())) throw ApiError{409,"Логин уже занят"};
        response.status = 201;
        response.set_content(Json{{"login",login},{"role",role}}.dump(),"application/json");
    });

    server.Put(R"(/api/users/([0-9]{1,18}))", [](const Request& request, Response& response) {
        auto admin = RequireAccount(request, "admin");
        auto role = Role(Body(request));
        auto id = request.matches[1].str();
        auto result = Query("UPDATE accounts SET role=$1 WHERE id=$2 AND id<>$3 RETURNING id",
                            {role.c_str(),id.c_str(),admin.id.c_str()});
        if (!PQntuples(result.get())) throw ApiError{409,"Проверьте пользователя. Свою роль менять нельзя"};
        response.status = 204;
    });
}
