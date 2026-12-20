const loginPanel = document.querySelector("#sign-in");
const loginForm = document.querySelector("#login-form");
const accountBar = document.querySelector("#account");
const currentUser = document.querySelector("#current-user");
const loginMessage = document.querySelector("#login-message");
const usersPanel = document.querySelector("#users");
const roles = {student: "Студент", teacher: "Преподаватель", admin: "Администратор"};

async function accessRequest(path, method = "GET", data = {}) {
  const response = await fetch(path, {
    method,
    headers: {"Content-Type": "application/json"},
    body: method === "GET" ? undefined : JSON.stringify(data),
    cache: "no-store",
  });
  const result = await response.json().catch(() => null);
  if (!response.ok) {
    if (response.status === 429) throw new Error("Слишком много запросов. Повторите через минуту.");
    throw new Error(result?.detail || "Сервис временно недоступен.");
  }
  return result;
}

function roleSelect(role) {
  const select = document.createElement("select");
  for (const [value, name] of Object.entries(roles)) {
    select.add(new Option(name, value, false, value === role));
  }
  return select;
}

async function showUsers() {
  const users = await accessRequest("/api/users");
  const rows = users.map(user => {
    const row = document.createElement("li");
    row.className = "account-row";
    const caption = document.createElement("strong");
    caption.textContent = user.login;
    const select = roleSelect(user.role);
    select.setAttribute("aria-label", "Роль " + user.login);
    const button = document.createElement("button");
    button.textContent = "Сохранить";
    button.addEventListener("click", async () => {
      button.disabled = true;
      try {
        await accessRequest("/api/users/" + user.id, "PUT", {role: select.value});
        document.querySelector("#users-message").textContent = "Роль сохранена.";
      } catch (error) {
        document.querySelector("#users-message").textContent = error.message;
      } finally {
        button.disabled = false;
      }
    });
    row.append(caption, select, button);
    return row;
  });
  document.querySelector("#user-list").replaceChildren(...rows);
}

async function enter(user) {
  loginPanel.hidden = true;
  accountBar.hidden = false;
  currentUser.textContent = user.login + " · " + roles[user.role];
  document.querySelector("#account-editor").hidden = user.role === "student";
  document.querySelector("#account-users").hidden = user.role !== "admin";
  if (location.pathname === "/users.html" && user.role === "admin") {
    usersPanel.hidden = false;
    await showUsers();
  } else if (location.pathname === "/quiz.html" || user.role === "student") {
    document.querySelector("#quiz-screen").hidden = false;
    startQuiz();
  } else {
    document.querySelector("#editor-screen").hidden = false;
    startEditor();
  }
}

loginForm.addEventListener("submit", async event => {
  event.preventDefault();
  const button = loginForm.querySelector("button");
  button.disabled = true;
  try {
    const user = await accessRequest("/api/login", "POST", Object.fromEntries(new FormData(loginForm)));
    loginForm.reset();
    await enter(user);
  } catch (error) {
    loginMessage.textContent = error.message;
  } finally {
    button.disabled = false;
  }
});

document.querySelector("#logout").addEventListener("click", async () => {
  try {
    await accessRequest("/api/logout", "POST");
    location.replace("/");
  } catch (error) {
    currentUser.textContent = error.message;
  }
});

document.querySelector("#new-account").addEventListener("submit", async event => {
  event.preventDefault();
  const form = event.target;
  const feedback = document.querySelector("#users-message");
  try {
    await accessRequest("/api/users", "POST", Object.fromEntries(new FormData(form)));
    form.reset();
    feedback.textContent = "Пользователь создан.";
    await showUsers();
  } catch (error) {
    feedback.textContent = error.message;
  }
});

accessRequest("/api/me").then(enter).catch(error => {
  loginPanel.hidden = false;
  if (error.message !== "Войдите в систему") loginMessage.textContent = error.message;
});
