# Домашнее задание к занятию "7.3. Подъём инфраструктуры в облаке" - Кухарев Андрей

## Задание 1

**Условие:** повторить демонстрацию лекции — развернуть VPC, 2 веб-сервера, бастион-сервер.

### Что сделано

Инфраструктура поднимается Terraform-конфигом из каталога [`terraform/`](terraform):

- [`terraform/main.tf`](terraform/main.tf) — сеть, подсети, NAT-шлюз, таблица маршрутов, security groups, три виртуальные машины;
- [`terraform/outputs.tf`](terraform/outputs.tf) — публичный IP бастиона и внутренние IP веб-серверов.

Схема получилась такая:

| Компонент | Зона | Публичный IP | Назначение |
|---|---|---|---|
| `hw73-bastion` | `ru-central1-a` | есть (1:1 NAT) | единственная точка входа по ssh |
| `hw73-web-1` | `ru-central1-d` | нет | nginx, доступ только изнутри сети |
| `hw73-web-2` | `ru-central1-e` | нет | nginx, доступ только изнутри сети |

Дополнительно:

- `yandex_vpc_network` + три подсети `10.10.1.0/24`, `10.10.2.0/24`, `10.10.3.0/24`;
- `yandex_vpc_gateway` + `yandex_vpc_route_table`: веб-серверы без публичного IP выходят в интернет через NAT-шлюз (иначе `apt install nginx` внутри облака не работает);
- security groups: бастион принимает ssh из интернета, веб-серверы — http только из сети `10.10.0.0/16` и ssh только с бастиона;
- все ВМ прерываемые (`preemptible = true`), диск 10 ГБ HDD, 2 ядра / 2 ГБ — минимальная конфигурация под учебный грант;
- доступ по ssh — по ключу `~/.ssh/id_ed25519.pub`, который Terraform передаёт в метаданные ВМ.

### Ход выполнения

```bash
cd terraform
terraform init
terraform validate
terraform apply -auto-approve
```

Результат применения:

```
Apply complete! Resources: 11 added, 0 changed, 0 destroyed.

Outputs:

bastion_public_ip = "89.169.147.145"
web_private_ips = [
  "10.10.2.14",
  "10.10.3.11",
]
```

ВМ в облаке (консоль Yandex Cloud):

![ВМ в Yandex Cloud](img/hw73-vm-list.png)

### С какими сложностями столкнулся

1. **Квота ядер.** В аккаунте на зону `ru-central1-a` разрешено 2 ядра (`compute.instanceCores.count.ru-central1-a limit=2`). Первая попытка создать три ВМ по 2 ядра в одной зоне закончилась ошибкой `ResourceExhausted: The limit on maximum number of cores has exceeded`. Решение — разнести ВМ по зонам: бастион в `ru-central1-a`, веб-серверы в `ru-central1-d` и `ru-central1-e`, в каждой зоне свой лимит в 2 ядра.
2. **Платформа `standard-v3` не поддерживает 1 ядро** — минимум 2. Поэтому все ВМ сделаны 2 ядра / 2 ГБ.
3. **Бастион был недоступен по ssh.** У подсети бастиона стояла таблица маршрутов с `0.0.0.0/0 → NAT-шлюз`, а сам бастион имеет публичный IP. Входящие пакеты приходили на его 1:1 NAT, а ответы уходили через NAT-шлюз с другим адресом, соединение рвалось: порт 22 отвечал таймаутом. Исправил, убрав `route_table_id` у подсети бастиона (NAT-шлюз нужен только подсетям без публичных IP), и пересоздал ВМ — старая осталась в кривом состоянии сетевой конфигурации.

## Задание 2

**Условие:** с помощью Ansible подключиться к web-a и web-b, установить на них nginx; написать нужный Ansible-playbook; провести тестирование и приложить скриншоты развернутых в облаке ВМ и успешно отработавшего плейбука.

### Что сделано

Каталог [`ansible/`](ansible):

- [`ansible/inventory.ini`](ansible/inventory.ini) — две группы хостов `web-a` (10.10.2.14) и `web-b` (10.10.3.11). У веб-серверов нет публичных IP, поэтому Ansible ходит к ним **через бастион**:

  ```ini
  ansible_ssh_common_args=-o ProxyCommand="ssh -W %h:%p -i ~/.ssh/id_ed25519 ubuntu@89.169.147.145"
  ```

- [`ansible/site.yml`](ansible/site.yml) — плейбук: обновление кэша apt, установка `nginx`, запуск и включение в автозагрузку, своя главная страница с именем хоста и IP из `ansible_facts`, проверка ответа `200` модулем `uri`, handler `reload nginx` по `notify`;
- [`ansible/ansible.cfg`](ansible/ansible.cfg) — путь к inventory и отключение проверки host key для временных ВМ.

### Выполнение

```bash
cd ansible
ansible all -m ping                      # проверка доступа через бастион
ansible-playbook site.yml                # установка nginx
```

Результат:

```
PLAY [Установка и настройка nginx на веб-серверах]

TASK [Обновить кэш apt] ......................... changed: [web-a], [web-b]
TASK [Установить nginx] ......................... changed: [web-a], [web-b]
TASK [Убедиться, что nginx запущен и включён] .... ok: [web-a], [web-b]
TASK [Положить свою главную страницу] ........... changed: [web-a], [web-b]
TASK [Проверить, что сайт отвечает кодом 200] .... ok: [web-a], [web-b]
RUNNING HANDLER [Перезагрузить nginx] ........... changed: [web-a], [web-b]

PLAY RECAP
web-a : ok=7 changed=4 unreachable=0 failed=0
web-b : ok=7 changed=4 unreachable=0 failed=0
```

Повторный запуск плейбука идемпотентен: те же задачи дают `changed=0`, потому что nginx уже установлен и страница совпадает.

![Успешно отработавший плейбук](img/hw73-ansible-playbook.png)

### Проверка результата

С бастиона (публично веб-серверы недоступны — так и задумано):

```bash
curl -sS -o /dev/null -w "HTTP %{http_code}\n" http://10.10.2.14/
curl -sS -o /dev/null -w "HTTP %{http_code}\n" http://10.10.3.11/
```

```
HTTP 200
HTTP 200
```

Страница на `web-a`:

```html
<h1>web-a</h1>
<p>hostname: fv4clnalqqljh5asglu6</p>
<p>ip: 10.10.2.14</p>
<p>установлено Ansible-плейбуком</p>
```

![Проверка HTTP с бастиона](img/hw73-curl-check.png)

## Уборка ресурсов

После проверки всё удаляется, чтобы не тратить грант:

```bash
cd terraform
terraform destroy
```

```
Destroy complete! Resources: 11 destroyed.
```

## Как повторить

```bash
# 1. Доступ к облаку (один раз)
yc init                                   # OAuth-токен, cloud-id, folder-id

# 2. Инфраструктура
cd terraform && terraform init && terraform apply

# 3. Ansible: IP-адреса из terraform output вписать в ansible/inventory.ini
cd ../ansible && ansible-playbook site.yml

# 4. Удалить всё
cd ../terraform && terraform destroy
```

Примечания:

- Terraform-провайдеры качаются с зеркала `terraform-mirror.yandexcloud.net` (файл `~/.terraformrc`), потому что `registry.terraform.io` из РФ недоступен;
- если инфраструктуру пересоздать, внутренние IP изменятся — их нужно обновить в `ansible/inventory.ini`;
- IP бастиона в `ProxyCommand` тоже обновляется после пересоздания.
