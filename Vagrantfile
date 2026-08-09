# ---- Module 4 solution: a disposable Ubuntu VM that installs Docker ---------
# Vagrantfile is Ruby. It describes DESIRED STATE; Vagrant talks to the provider
# (VirtualBox here) to make reality match.
#
#   vagrant up                 create + boot + provision (first time only)
#   vagrant ssh                shell into it
#   vagrant provision          re-run provisioners on a running VM
#   vagrant reload --provision reboot and re-provision
#   vagrant halt               power off, keep disk
#   vagrant destroy -f         delete it entirely -- this is the point of IaC

Vagrant.configure("2") do |config|

  # A "box" is a pre-built base image -- the VM equivalent of a Docker image.
  config.vm.box = "ubuntu/jammy64"
  config.vm.box_check_update = false
  config.vm.hostname = "docker-host"

  # Host-only network: reachable from your laptop at a fixed IP.
  config.vm.network "private_network", ip: "192.168.56.20"

  # Port forwarding: localhost:8080 on the host -> 8080 inside the guest, which
  # is where the nginx tier will be published.
  config.vm.network "forwarded_port", guest: 8080, host: 8080, auto_correct: true

  # This project folder appears inside the VM at /vagrant. Edit files on the
  # host with your normal editor, run them in the guest.
  config.vm.synced_folder "..", "/vagrant", disabled: false

  config.vm.provider "virtualbox" do |vb|
    vb.name   = "day6-docker-host"
    vb.memory = 2048
    vb.cpus   = 2
  end

  # Shell provisioner. Runs ONCE on first `vagrant up` -- which is exactly why
  # the script must be idempotent, so `vagrant provision` is always safe.
  config.vm.provision "shell", path: "provision.sh"

  config.vm.post_up_message = <<~MSG
    VM is up.
      vagrant ssh
      cd /vagrant/solutions && docker compose up -d --build
      then open http://localhost:8080 on your host
  MSG
end
