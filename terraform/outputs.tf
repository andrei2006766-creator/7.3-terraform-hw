output "bastion_public_ip" {
  value = yandex_compute_instance.bastion.network_interface[0].nat_ip_address
}

output "web_private_ips" {
  value = yandex_compute_instance.web[*].network_interface[0].ip_address
}