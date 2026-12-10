function(target='server')

  local template = import 'template.json';
  local rawNodes = import 'nodes.json';
  local rawUsers = import 'users.json';

  local nonEmpty(s) = std.isString(s) && std.length(s) > 0;
  local toList(v) = if std.isArray(v) then v else [v];
  local managedTypes = ['vless', 'hysteria2', 'anytls', 'tuic', 'trojan'];
  local isManaged(ib) = std.member(managedTypes, std.get(ib, 'type', ''));
  local isReality(ib) =
    std.get(ib, 'type') == 'vless' &&
    std.get(std.get(std.get(ib, 'tls', {}), 'reality', {}), 'enabled', false);

  local normalizePins(nodeName, tag, field, v) =
    local list =
      if std.isString(v) then [v]
      else if std.isArray(v) then v
      else error 'Поле "client.' + field + '" у "' + nodeName + '/' + tag + '" должно быть строкой или массивом строк';
    if std.length(list) == 0 || !std.all([nonEmpty(x) for x in list]) then
      error 'Поле "client.' + field + '" у "' + nodeName + '/' + tag + '" должно содержать непустые base64-строки'
    else
      list;

  // =====================================================================
  // 1. ПРОВЕРКА ВХОДНЫХ ДАННЫХ
  // =====================================================================

  local allNodeNames = std.objectFields(rawNodes);

  assert std.all([
    local n = rawNodes[name];
    if !std.isObject(n) then
      error 'Сервер "' + name + '" в nodes.json должен быть объектом'
    else if !nonEmpty(std.get(n, 'tag')) then
      error 'У сервера "' + name + '" в nodes.json отсутствует "tag"'
    else if !nonEmpty(std.get(n, 'server')) then
      error 'У сервера "' + name + '" в nodes.json отсутствует "server"'
    else if !std.isArray(std.get(n, 'inbounds')) then
      error 'У сервера "' + name + '" в nodes.json поле "inbounds" должно быть массивом'
    else
      local tags = [
        if !std.isObject(ib) || !nonEmpty(std.get(ib, 'type')) || !nonEmpty(std.get(ib, 'tag')) then
          error 'У сервера "' + name + '" каждый элемент "inbounds" должен содержать "type" и "tag"'
        else
          ib.tag
        for ib in n.inbounds
      ];
      if !std.all([nonEmpty(t) for t in tags]) then
        false
      else if std.length(std.set(tags)) != std.length(tags) then
        error 'У сервера "' + name + '" в "inbounds" повторяются значения "tag"'
      else
        true
    for name in allNodeNames
  ]);

  local enabledNodeNames = [
    name
    for name in allNodeNames
    if std.get(rawNodes[name], 'enabled', true)
  ];
  assert std.length(enabledNodeNames) > 0 : 'В nodes.json нет ни одного активного сервера';

  local enabledNodeTags = [rawNodes[name].tag for name in enabledNodeNames];
  assert std.length(std.set(enabledNodeTags)) == std.length(enabledNodeTags) :
         'В nodes.json у активных серверов повторяются "tag"';

  local allInboundTags = std.set(std.flatMap(
    function(name) [ib.tag for ib in rawNodes[name].inbounds if isManaged(ib)],
    allNodeNames
  ));

  local users = [
    local u = rawUsers[name];
    if !std.isObject(u) then
      error 'Пользователь "' + name + '" в users.json должен быть объектом'
    else if !nonEmpty(std.get(u, 'uuid')) then
      error 'У пользователя "' + name + '" отсутствует или пуст "uuid"'
    else if std.objectHas(u, 'protocols') && !std.isArray(u.protocols) then
      error 'У пользователя "' + name + '" поле "protocols" должно быть массивом'
    else if std.objectHas(u, 'nodes') && !std.isArray(u.nodes) then
      error 'У пользователя "' + name + '" поле "nodes" должно быть массивом'
    else
      u { name: name }
    for name in std.objectFields(rawUsers)
  ];

  local uuids = [u.uuid for u in users];
  assert std.length(std.set(uuids)) == std.length(uuids) : 'В users.json повторяются "uuid"';

  assert std.all([
    if !std.member(allInboundTags, p) then
      error 'Неизвестный протокол "' + p + '" у "' + u.name + '". Доступны: [' +
            std.join(', ', allInboundTags) + ']'
    else true
    for u in users
    for p in std.get(u, 'protocols', [])
  ]);

  assert std.all([
    if !std.member(allNodeNames, n) then
      error 'Неизвестный сервер "' + n + '" у "' + u.name + '". Доступны: [' +
            std.join(', ', allNodeNames) + ']'
    else true
    for u in users
    for n in std.get(u, 'nodes', [])
  ]);

  // =====================================================================
  // 2. ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ
  // =====================================================================

  local userAllowed(u, nodeName, ibTag) =
    std.get(u, 'enabled', true) &&
    (!std.objectHas(u, 'nodes') || std.member(u.nodes, nodeName)) &&
    (!std.objectHas(u, 'protocols') || std.member(u.protocols, ibTag));

  local usersFor(nodeName, ibTag) = [
    u
    for u in users
    if userAllowed(u, nodeName, ibTag)
  ];

  // Убираем из серверного инбаунда только служебные поля ("client", "enabled")
  local stripMeta(ib) = {
    [k]: ib[k]
    for k in std.objectFields(ib)
    if k != 'client' && k != 'enabled'
  };

  local formatServerUser(ib, u) =
    if ib.type == 'vless' then
      { name: u.name, uuid: u.uuid } +
      (if !std.objectHas(ib, 'transport') then { flow: 'xtls-rprx-vision' } else {})
    else if std.member(['hysteria2', 'anytls', 'trojan'], ib.type) then
      { name: u.name, password: u.uuid }
    else if ib.type == 'tuic' then
      { name: u.name, uuid: u.uuid, password: u.uuid }
    else
      error 'Неподдерживаемый тип инбаунда "' + ib.type + '" (tag: "' + ib.tag + '")';

  local protoSuffix(ib) =
    if isReality(ib) then 'Reality'
    else if ib.type == 'hysteria2' then 'Hy2'
    else if ib.type == 'anytls' then 'AnyTLS'
    else if ib.type == 'tuic' then 'TUIC'
    else if ib.type == 'trojan' then 'Trojan'
    else ib.tag;

  local firstShortId(ib) =
    local raw = std.get(std.get(std.get(ib, 'tls', {}), 'reality', {}), 'short_id', ['']);
    local list = toList(raw);
    if std.length(list) > 0 then list[0] else '';

  local clientTls(nodeName, ib, c, extra={}) =
    local sni = std.get(c, 'sni', std.get(std.get(ib, 'tls', {}), 'server_name', ''));
    assert nonEmpty(sni) : 'Для "' + nodeName + '/' + ib.tag + '" не указан "client.sni"';
    {
      enabled: true,
      server_name: sni,
    }
    + extra
    + (if std.objectHas(c, 'certificate_public_key_sha256') then {
         certificate_public_key_sha256: normalizePins(nodeName, ib.tag, 'certificate_public_key_sha256', c.certificate_public_key_sha256),
       } else {})
    + (if std.objectHas(c, 'certificate_sha256') then {
         certificate_sha256: normalizePins(nodeName, ib.tag, 'certificate_sha256', c.certificate_sha256),
       } else {});

  local buildClientOutbound(nodeName, node, ib, u) =
    local c = std.get(ib, 'client', {});
    assert std.isObject(c) : 'Поле "client" у "' + nodeName + '/' + ib.tag + '" должно быть объектом или false';
    local extra = std.get(c, 'extra', {});
    assert std.isObject(extra) : 'Поле "client.extra" у "' + nodeName + '/' + ib.tag + '" должно быть объектом';

    local server = std.get(c, 'server', node.server);
    local port = std.get(c, 'port', std.get(ib, 'listen_port', 443));
    local tag = std.get(c, 'tag', node.tag);

    local baseOutbound =
      if ib.type == 'hysteria2' then
        {
          type: 'hysteria2',
          tag: tag,
          server: server,
          server_port: port,
          password: u.uuid,
          tls: clientTls(nodeName, ib, c, { alpn: ['h3'] }),
        }
        + (if std.objectHas(ib, 'obfs') then { obfs: ib.obfs } else {})
      else if isReality(ib) then
        local sni = std.get(c, 'sni', std.get(std.get(ib, 'tls', {}), 'server_name', ''));
        local pub = std.get(c, 'public_key', '');
        local fp = std.get(c, 'fingerprint', '');
        assert nonEmpty(sni) : 'Для "' + nodeName + '/' + ib.tag + '" не указан "tls.server_name" (или "client.sni")';
        assert nonEmpty(pub) : 'Для "' + nodeName + '/' + ib.tag + '" не указан "client.public_key"';
        {
          type: 'vless',
          tag: tag,
          server: server,
          server_port: port,
          uuid: u.uuid,
        }
        + (if !std.objectHas(ib, 'transport') then { flow: 'xtls-rprx-vision' } else {})
        + {
          tls: {
                 enabled: true,
                 server_name: sni,
               }
               + (if nonEmpty(fp) then {
                    utls: {
                      enabled: true,
                      fingerprint: fp,
                    },
                  } else {})
               + {
                 reality: {
                   enabled: true,
                   public_key: pub,
                   short_id: firstShortId(ib),
                 },
               },
        }
      else if ib.type == 'anytls' then
        {
          type: 'anytls',
          tag: tag,
          server: server,
          server_port: port,
          password: u.uuid,
          tls: clientTls(nodeName, ib, c),
        }
      else if ib.type == 'tuic' then
        {
          type: 'tuic',
          tag: tag,
          server: server,
          server_port: port,
          uuid: u.uuid,
          password: u.uuid,
          congestion_control: std.get(ib, 'congestion_control', 'bbr'),
          udp_relay_mode: 'native',
          tls: clientTls(nodeName, ib, c, { alpn: ['h3'] }),
        }
      else if ib.type == 'trojan' then
        {
          type: 'trojan',
          tag: tag,
          server: server,
          server_port: port,
          password: u.uuid,
          tls: clientTls(nodeName, ib, c),
        }
      else
        error 'Экспорт в клиент не настроен для типа инбаунда "' + ib.type + '" (tag: "' + ib.tag + '")';

    std.mergePatch(baseOutbound, extra);

  // =====================================================================
  // 3. СЕРВЕРНЫЕ КОНФИГИ (target='server') И КЛИЕНТСКИЕ НОДЫ (target='client')
  // =====================================================================

  // template.json — чистая база (log, dns, outbounds, route); inbounds отбрасываем на случай старого шаблона
  local baseConfig = {
    [k]: template[k]
    for k in std.objectFields(template)
    if k != 'inbounds'
  };

  local buildServerInbounds(nodeName) =
    local node = rawNodes[nodeName];
    local built = std.flatMap(
      function(ib)
        if !std.get(ib, 'enabled', true) then
          []
        else if !isManaged(ib) then
          [stripMeta(ib)]
        else
          local matched = usersFor(nodeName, ib.tag);
          if std.length(matched) > 0 then
            [stripMeta(ib) + {
              users: [formatServerUser(ib, u) for u in matched],
            }]
          else
            [],
      node.inbounds
    );
    assert std.length(built) > 0 : 'Для сервера "' + nodeName + '" не осталось ни одного активного инбаунда';
    built;

  local serverOutputs = std.foldl(
    function(acc, nodeName)
      acc {
        [nodeName + '/00-base.json']: baseConfig,
        [nodeName + '/10-inbounds.json']: {
          inbounds: buildServerInbounds(nodeName),
        },
      },
    enabledNodeNames,
    {}
  );

  local clientOutboundsFor(u, nodeName) =
    local node = rawNodes[nodeName];
    local outs = [
      buildClientOutbound(nodeName, node, ib, u)
      for ib in node.inbounds
      if std.get(ib, 'enabled', true) &&
       isManaged(ib) &&
       std.get(ib, 'client', null) != false &&
       userAllowed(u, nodeName, ib.tag)
    ];
    local tags = [o.tag for o in outs];
    assert std.length(std.set(tags)) == std.length(tags) :
           'У сервера "' + nodeName + '" дублируются клиентские теги. Задайте "client.tag" явно.';
    outs;

  local clientOutputs = std.foldl(
    function(acc, u)
      acc + std.foldl(
        function(uAcc, nodeName)
          local outs = clientOutboundsFor(u, nodeName);
          if std.length(outs) > 0 then
            uAcc { [u.name + '/' + nodeName + '.json']: outs }
          else
            uAcc,
        enabledNodeNames,
        {}
      ),
    users,
    {}
  );

  if target == 'server' then
    serverOutputs
  else if target == 'client' then
    clientOutputs
  else
    error 'Неизвестный target "' + target + '". Ожидается "server" или "client".'
