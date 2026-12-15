terraform {
  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "~> 0.266"
    }
  }
}

provider "yandex" {
  cloud_id  = "b1g85a9omu0lkftfk79p"
  folder_id = "b1g891stmo0gkvn00sdl"
  zone      = "ru-central1-a"
}

locals {
  ssh_key = file("~/.ssh/id_ed25519.pub")

  # В аккаунте квота 2 ядра на зону, поэтому ВМ разложены по трём зонам:
  # бастион - ru-central1-a, веб-серверы - ru-central1-d и ru-central1-e.
  web_zones   = ["ru-central1-d", "ru-central1-e"]
  web_subnets = [yandex_vpc_subnet.subnet_d.id, yandex_vpc_subnet.subnet_e.id]
}

# --- Сеть ---
resource "yandex_vpc_network" "net" {
  name = "hw73-net"
}

# --- Выход в интернет для ВМ без публичного IP ---
resource "yandex_vpc_gateway" "nat" {
  name = "hw73-nat-gw"
  shared_egress_gateway {}
}

resource "yandex_vpc_route_table" "rt" {
  name       = "hw73-rt"
  network_id = yandex_vpc_network.net.id

  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id         = yandex_vpc_gateway.nat.id
  }
}

# --- Подсети: по одной в каждой зоне ---
# У подсети бастиона НЕТ route_table_id: бастион выходит в интернет через свой
# публичный IP (1:1 NAT). NAT-шлюз нужен только подсетям веб-серверов.
resource "yandex_vpc_subnet" "subnet_a" {
  name           = "hw73-subnet-a"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.10.1.0/24"]
}

resource "yandex_vpc_subnet" "subnet_d" {
  name           = "hw73-subnet-d"
  zone           = "ru-central1-d"
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.10.2.0/24"]
  route_table_id = yandex_vpc_route_table.rt.id
}

resource "yandex_vpc_subnet" "subnet_e" {
  name           = "hw73-subnet-e"
  zone           = "ru-central1-e"
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.10.3.0/24"]
  route_table_id = yandex_vpc_route_table.rt.id
}

# --- Security groups ---
resource "yandex_vpc_security_group" "bastion" {
  name       = "hw73-sg-bastion"
  network_id = yandex_vpc_network.net.id

  ingress {
    description    = "ssh from anywhere"
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description    = "all outbound"
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_vpc_security_group" "web" {
  name       = "hw73-sg-web"
  network_id = yandex_vpc_network.net.id

  ingress {
    description    = "http from inside the network"
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["10.10.0.0/16"]
  }

  ingress {
    description       = "ssh only from bastion"
    protocol          = "TCP"
    port              = 22
    security_group_id = yandex_vpc_security_group.bastion.id
  }

  egress {
    description    = "all outbound"
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

# --- Образ ---
data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2204-lts"
}

# --- Бастион: единственная ВМ с публичным IP ---
resource "yandex_compute_instance" "bastion" {
  name        = "hw73-bastion"
  platform_id = "standard-v3"
  zone        = "ru-central1-a"

  resources {
    cores  = 2
    memory = 2
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.image_id
      size     = 10
      type     = "network-hdd"
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.subnet_a.id
    nat                = true
    security_group_ids = [yandex_vpc_security_group.bastion.id]
  }

  metadata = {
    ssh-keys = "ubuntu:${local.ssh_key}"
  }

  scheduling_policy {
    preemptible = true
  }
}

# --- Два веб-сервера: без публичного IP, nginx ставится через Ansible ---
resource "yandex_compute_instance" "web" {
  count       = 2
  name        = "hw73-web-${count.index + 1}"
  platform_id = "standard-v3"
  zone        = local.web_zones[count.index]

  resources {
    cores  = 2
    memory = 2
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.image_id
      size     = 10
      type     = "network-hdd"
    }
  }

  network_interface {
    subnet_id          = local.web_subnets[count.index]
    nat                = false
    security_group_ids = [yandex_vpc_security_group.web.id]
  }

  metadata = {
    ssh-keys = "ubuntu:${local.ssh_key}"
  }

  scheduling_policy {
    preemptible = true
  }
}
