// =====================================================================
// 1. ВХОДНЫЕ ДАННЫЕ И НАСТРОЙКИ
// =====================================================================

// Базовый шаблон sing-box (ваш чистый JSON-файл)
local baseTemplate = import 'template.json';

// Секретные настройки (соль, группы, список пользователей) — в .gitignore.
// Пример формата см. в config.libsonnet.example
local cfg = import 'config.libsonnet';

// Индекс всех серверов из папки servers/.
// Этот файл генерируется автоматически скриптом scripts/build.sh перед сборкой.
// Внутри лежат два раздела:
//   index.shared   — общие файлы из servers/*.json:          { 'Sota': ..., 'Jmail': ... }
//   index.personal — личные файлы из servers/users/<имя>/:   { 'alice': { 'srv-vps1': ... } }
local index = import '_index.libsonnet';

assert std.isString(std.get(cfg, 'salt')) && std.length(cfg.salt) > 0 :
  'В config.libsonnet отсутствует или пусто поле "salt"';
assert std.isObject(std.get(cfg, 'users')) && std.length(std.objectFields(cfg.users)) > 0 :
  'В config.libsonnet отсутствует или пуст объект "users"';

// Функция вычисления хеша для скрытого имени файла (первые 16 символов SHA-256)
local hash(name) = std.substr(std.sha256(name + '.' + cfg.salt), 0, 16);
local users = cfg.users;


// =====================================================================
// 2. ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ И ПРОВЕРКИ
// =====================================================================

// Убирает дубликаты из массива с сохранением порядка.
local dedup(arr) = std.foldl(
  function(acc, x) if std.member(acc, x) then acc else acc + [x],
  arr,
  []
);

// Проверяет, что каждая нода — валидный JSON-объект с обязательными полями type и tag.
local validateNode(source, node) =
  if !std.isObject(node) then
    error 'Ошибка в "' + source + '": элемент списка серверов должен быть JSON-объектом'
  else if !std.objectHas(node, 'type') || !std.objectHas(node, 'tag') then
    error 'Ошибка в "' + source + '": у сервера отсутствуют обязательные поля "type" или "tag"'
  else
    node;

// Приводит любой JSON-файл из папки servers/ к плоскому массиву outbound-объектов:
//   1) Массив [ { ... }, { ... } ]         -> берём как есть
//   2) Объект { "outbounds": [ ... ] }     -> достаём массив outbounds
//   3) Один сервер { "type": "vless"... }  -> оборачиваем в массив [data]
//   4) Всё остальное                       -> останавливаем сборку с подсказкой
local normalize(source, data) =
  local nodes =
    if std.isArray(data) then data
    else if std.isObject(data) then
      if std.objectHas(data, 'outbounds') then data.outbounds
      else if std.objectHas(data, 'type') then [data]
      else error 'Неверный формат "' + source + '": найден объект с ключами [' +
                 std.join(', ', std.objectFields(data)) +
                 ']. Уберите лишнюю обёртку — оставьте массив [...] или {"outbounds": [...]}.'
    else error 'Неверный формат "' + source + '": ожидается JSON-массив или объект.';
  [validateNode(source, n) for n in nodes];

// Рекурсивно обходит JSON-объект и заменяет строки-плейсхолдеры на финальные теги.
local replaceTags(v) =
  if std.isString(v) then
    if v == 'proxy_out' then '🚀 Proxy'
    else if v == 'direct_out' then '🇷🇺 Cheburnet'
    else v
  else if std.isArray(v) then [replaceTags(x) for x in v]
  else if std.isObject(v) then { [k]: replaceTags(v[k]) for k in std.objectFields(v) }
  else v;

local cleanBase = replaceTags(baseTemplate);


// =====================================================================
// 3. ГЛАВНАЯ ФУНКЦИЯ СБОРКИ ОДНОГО КОНФИГА
// =====================================================================

local make(userName, serverNames, device='default') =
  local availableShared = std.objectFields(index.shared);

  // 1) Общие серверы из servers/*.json
  local sharedProxies = std.flatMap(
    function(name)
      if std.objectHas(index.shared, name) then
        normalize('servers/' + name + '.json', index.shared[name])
      else
        error 'Сервер "' + name + '" (для ' + userName + ') не найден в servers/. Доступны: [' +
              std.join(', ', availableShared) + ']',
    dedup(serverNames)
  );

  // 2) Личные серверы из servers/users/<userName>/*.json
  local personalMap = std.get(index.personal, userName, {});
  local personalProxies = std.flatMap(
    function(fname)
      normalize('servers/users/' + userName + '/' + fname + '.json', personalMap[fname]),
    std.objectFields(personalMap)
  );

  local proxies = sharedProxies + personalProxies;
  local tags = [p.tag for p in proxies];

  assert std.length(proxies) > 0 : 'У пользователя "' + userName + '" получился пустой список серверов';

  cleanBase + {
    outbounds:
      [{ type: 'direct', tag: '🇷🇺 Cheburnet' }] +
      [{
        type: 'selector',
        tag: '🚀 Proxy',
        outbounds: tags,
        default: tags[0],
        interrupt_exist_connections: true,
      }] +
      proxies,
  } + (if device == 'windows' then {
    inbounds: [
      if std.get(ib, 'type') == 'tun' then
        { [k]: ib[k] for k in std.objectFields(ib) if k != 'auto_redirect' }
      else ib
      for ib in cleanBase.inbounds
    ],
  } else {});


// =====================================================================
// 4. ИТОГОВЫЙ ВЫВОД (jsonnet -m)
// =====================================================================

// 1. Основные конфиги (пример: "alice-11283316febcc147.json")
{
  [name + '-' + hash(name) + '.json']: make(name, users[name])
  for name in std.objectFields(users)
}
// 2. Варианты для Windows (пример: "alice-11283316febcc147-windows.json")
+ {
  [name + '-' + hash(name) + '-windows.json']: make(name, users[name], device='windows')
  for name in std.objectFields(users)
}
