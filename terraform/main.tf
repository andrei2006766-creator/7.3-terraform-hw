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
}

# --- Сеть ---
resource "yandex_vpc_network" "net" {
  name = "hw73-net"
}

resource "yandex_vpc_subnet" "subnet_a" {
  name           = "hw73-subnet-a"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.10.1.0/24"]
  route_table_id = yandex_vpc_route_table.rt.id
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
    description    = "http"
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["10.10.1.0/24"]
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

# --- Бастион: единственный с публичным IP ---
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
