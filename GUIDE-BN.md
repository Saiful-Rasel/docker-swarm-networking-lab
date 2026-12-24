# Docker Swarm Overlay Network প্র্যাকটিস গাইড (দুই মেশিন, দুই আলাদা ISP)

দুইজন দুই আলাদা রাউটার আর আলাদা ISP-তে থেকেও একটা Docker Swarm বানাব, তারপর overlay network দিয়ে দুই মেশিনের কন্টেইনারকে একে অপরের সাথে কথা বলাব।

- **NODE1** = আপনার মেশিন (Swarm **manager**)
- **NODE2** = স্টুডেন্টের মেশিন (Swarm **worker**)

প্রতিটা কমান্ডের উপরে লেখা আছে সেটা **কোন মেশিনে** চালাতে হবে। ভুল মেশিনে চালালে কাজ করবে না।

> শুধু নিজের PC-তে আগে একবার পুরোটা চালিয়ে দেখতে চাইলে শেষের **"পরিশিষ্ট: এক PC-তে সিমুলেশন"** অংশটা দেখুন।

---

## ০. কী কী শিখব

| ধাপ | বিষয় |
| --- | --- |
| ১–৩ | Tailscale দিয়ে দুই আলাদা ISP-র মেশিন জোড়া লাগানো |
| ৪ | Swarm বানানো (init + join) |
| ৫ | Overlay network বানানো |
| ৬ | Exercise ১: দুই মেশিনের কন্টেইনারের মধ্যে ping |
| ৭ | Exercise ২: Service + DNS (VIP আর `tasks.`) |
| ৮ | Exercise ৩: Routing mesh |
| ৯ | Exercise ৪: VXLAN প্যাকেট নিজের চোখে দেখা |
| ১০ | Exercise ৫: Encrypted overlay |
| ১১ | Exercise ৬: একটা node বন্ধ হলে কী হয় (failover) |
| ১২ | সব মুছে ফেলা |

---

## ১. প্রস্তুতি (NODE1 আর NODE2 দুইজনেই)

- **Linux** হলে সবচেয়ে ভালো (Ubuntu ২২.০৪/২৪.০৪)। Mac বা Windows-এর **Docker Desktop**-এ Docker একটা VM-এর ভেতরে চলে, তাই Swarm-এর ট্রাফিক Tailscale পর্যন্ত ঠিকমতো যায় না। এমন হলে VirtualBox-এ একটা Ubuntu VM বানিয়ে সেখানে কাজ করুন।
- Docker install করা থাকতে হবে, আর দুইজনের ভার্সন কাছাকাছি হলে ভালো:

**NODE1 আর NODE2:**
```bash
docker version --format '{{.Server.Version}}'
```

---

## ২. Tailscale install (NODE1 আর NODE2 দুইজনেই)

দুই আলাদা ISP-র মেশিন সরাসরি একে অপরকে খুঁজে পায় না, কারণ দুইটাই রাউটার/CGNAT-এর পেছনে থাকে। Tailscale (ফ্রি) দুই মেশিনকে একটা প্রাইভেট ভার্চুয়াল LAN-এ জুড়ে দেয়। AWS লাগবে না, রাউটারে port forward-ও করতে হবে না।

**NODE1 আর NODE2:**
```bash
curl -fsSL https://tailscale.com/install.sh | sh
```

**NODE1 আর NODE2:**
```bash
sudo tailscale up
```

একটা লিংক আসবে, ব্রাউজারে খুলে লগইন করুন।

- **NODE1** (আপনি): Tailscale admin console → **Users → Invite** দিয়ে স্টুডেন্টকে আপনার tailnet-এ ইনভাইট করুন।
- **NODE2** (স্টুডেন্ট): ইনভাইট accept করে সেই tailnet-এ লগইন করবে।

নিজের Tailscale IP দেখতে:

**NODE1 আর NODE2:**
```bash
tailscale ip -4
```

`100.x.x.x` ধরনের একটা IP আসবে। এই গাইডে এগুলোকে লিখব:

- `NODE1_IP` = NODE1-এর `100.x.x.x`
- `NODE2_IP` = NODE2-এর `100.x.x.x`

---

## ৩. কানেকশন আর ফায়ারওয়াল চেক

**NODE1:**
```bash
tailscale ping NODE2_IP
```

**NODE2:**
```bash
tailscale ping NODE1_IP
```

রিপ্লাই এলে দুই মেশিন জোড়া লেগে গেছে।
- `via DERP` দেখালে ট্রাফিক একটা relay সার্ভার ঘুরে যাচ্ছে। কাজ করবে, শুধু একটু slow হবে।
- `direct` দেখালে সবচেয়ে ভালো।

ufw চালু থাকলে Tailscale-এর ট্রাফিক allow করে দিন। এতে Swarm-এর সব পোর্ট (2377/tcp, 7946/tcp+udp, 4789/udp) আর encrypted network-এর ESP প্রোটোকল একসাথে খুলে যায়:

**NODE1 আর NODE2:**
```bash
sudo ufw allow in on tailscale0
```

---

## ৪. Swarm বানানো

**NODE1** (manager হবে):
```bash
docker swarm init --advertise-addr NODE1_IP --data-path-addr NODE1_IP
```

- `--advertise-addr` বলে দেয় অন্য node কোন IP দিয়ে manager-এর সাথে যোগাযোগ করবে।
- `--data-path-addr` বলে দেয় overlay-এর ডেটা (VXLAN) কোন IP দিয়ে যাবে।
- দুইটাতেই Tailscale IP দিন, তাহলে সব ট্রাফিক Tailscale দিয়ে যাবে।

আউটপুটে এমন একটা কমান্ড আসবে:

```
docker swarm join --token SWMTKN-1-xxxx... NODE1_IP:2377
```

এই কমান্ডটা স্টুডেন্টকে পাঠিয়ে দিন। পরে আবার দেখতে চাইলে **NODE1**-এ চালান: `docker swarm join-token worker`

**NODE2** (worker হবে), NODE1-এর দেওয়া কমান্ডের শেষে `--data-path-addr` যোগ করে:
```bash
docker swarm join --token SWMTKN-1-xxxx... NODE1_IP:2377 --advertise-addr NODE2_IP --data-path-addr NODE2_IP
```

**NODE1:**
```bash
docker node ls
```

এমন দেখাবে (NODE2-এর হোস্টনেম স্টুডেন্টের মেশিনের নাম অনুযায়ী হবে):
```
HOSTNAME   STATUS   AVAILABILITY   MANAGER STATUS
node1  *   Ready    Active         Leader
node2      Ready    Active
```

দুইটাই `Ready` দেখালে Swarm তৈরি। ✅

> মনে রাখবেন: `docker service ...`, `docker node ...` আর overlay network বানানোর কমান্ড শুধু **manager (NODE1)**-এ চলে।

---

## ৫. Overlay network বানানো

**NODE1:**
```bash
docker network create -d overlay --attachable --opt com.docker.network.driver.mtu=1280 lab-net
```

- `-d overlay`: এমন একটা নেটওয়ার্ক যেটা সব node জুড়ে ছড়ানো থাকে।
- `--attachable`: শুধু service না, সাধারণ `docker run` কন্টেইনারও এতে যোগ দিতে পারবে। প্র্যাকটিসের জন্য এটা খুব কাজের।
- `mtu=1280`: Tailscale নিজের হেডার যোগ করে, তাই MTU কমিয়ে দিতে হয়। না দিলে ছোট ping চলবে কিন্তু বড় রিকোয়েস্ট আটকে যাবে। কন্টেইনারের ভেতরে MTU আরও ৫০ কম দেখাবে (১২৩০), কারণ VXLAN নিজেও ৫০ বাইটের হেডার নেয়।

**NODE1:**
```bash
docker network ls --filter driver=overlay
```

`ingress` (Swarm নিজেই বানায়) আর `lab-net` দেখাবে।

> NODE2-তে `lab-net` প্রথমে দেখা যাবে না। ওখানে কোনো কন্টেইনার এই নেটওয়ার্কে যোগ দিলে তখনই সেটা NODE2-তে তৈরি হয়। এটা স্বাভাবিক।

---

## ৬. Exercise ১: দুই মেশিনের কন্টেইনারের মধ্যে ping

**NODE1:**
```bash
docker run -d --name box1 --network lab-net alpine sleep 1d
```

**NODE2:**
```bash
docker run -d --name box2 --network lab-net alpine sleep 1d
```

**NODE1** (box1 থেকে নাম দিয়ে box2-কে ping):
```bash
docker exec box1 ping -c 3 box2
```

**NODE2** (উল্টো দিক থেকে):
```bash
docker exec box2 ping -c 3 box1
```

`0% packet loss` এলে আলাদা ISP-তে থাকা দুই মেশিনের কন্টেইনার একই নেটওয়ার্কে আছে, আর একে অপরকে **নাম দিয়ে** খুঁজে পাচ্ছে। ✅

দুই কন্টেইনারের IP দেখুন। দুইটাই একই subnet-এ (যেমন `10.0.1.x`):

**NODE1:**
```bash
docker exec box1 ip -4 addr show eth0
```

**NODE2:**
```bash
docker exec box2 ip -4 addr show eth0
```

---

## ৭. Exercise ২: Service + DNS (VIP আর `tasks.`)

**NODE1:**
```bash
docker service create --name web --network lab-net --replicas 2 --publish 8080:80 --placement-pref spread=node.hostname nginx:alpine
```

**NODE1:**
```bash
docker service ps web
```

দেখবেন `web.1` একটা node-এ আর `web.2` আরেকটা node-এ চলছে (`spread` এর জন্যই এটা হয়)।

**NODE2:**
```bash
docker exec box2 sh -c "nslookup web; nslookup tasks.web; wget -qO- web | grep title"
```

কী শিখলাম:
- `web` দিয়ে খুঁজলে **একটা** IP আসে। এটা **VIP** (Virtual IP), আর এর পেছনে Swarm নিজেই load balance করে।
- `tasks.web` দিয়ে খুঁজলে **প্রতিটা replica-র আসল IP** আলাদা আলাদা আসে।
- `<title>Welcome to nginx!</title>` এলে NODE2 থেকে overlay দিয়ে service-এ রিকোয়েস্ট পৌঁছাচ্ছে। ✅

---

## ৮. Exercise ৩: Routing mesh

`--publish 8080:80` দেওয়ায় **সব node**-এর 8080 পোর্টে service পাওয়া যায়, কন্টেইনার সেই node-এ না থাকলেও।

**NODE1:**
```bash
curl -s -o /dev/null -w "NODE1 -> %{http_code}\n" http://NODE1_IP:8080
```

```bash
curl -s -o /dev/null -w "NODE2 -> %{http_code}\n" http://NODE2_IP:8080
```

দুইটাতেই `200` আসবে।

এবার replica কমিয়ে ১-এ আনুন, তারপর উপরের দুইটা curl আবার চালান:

**NODE1:**
```bash
docker service scale web=1
```

এখন কন্টেইনার মাত্র একটা node-এ আছে, তবুও দুই IP-তেই `200` আসবে। যে node-এ কন্টেইনার নেই, সে রিকোয়েস্টটা **ingress overlay** দিয়ে অন্য node-এ পাঠিয়ে দেয়। একেই বলে routing mesh। ✅

**NODE1** (আবার ২-এ ফেরত):
```bash
docker service scale web=2
```

---

## ৯. Exercise ৪: VXLAN প্যাকেট নিজের চোখে দেখা

Overlay-এর ট্রাফিক আসলে UDP **4789** পোর্টে VXLAN প্যাকেটের ভেতরে মুড়ে পাঠানো হয়।

**NODE2** (ক্যাপচার চালু করে রাখুন):
```bash
sudo tcpdump -ni tailscale0 udp port 4789
```

(`tcpdump` না থাকলে প্রথমে `sudo apt install -y tcpdump`)

**NODE1** (অন্য টার্মিনালে):
```bash
docker exec box1 ping -c 3 box2
```

NODE2-এর টার্মিনালে এমন লাইন দেখবেন:
```
IP NODE1_IP.xxxxx > NODE2_IP.4789: VXLAN, flags [I] (0x08), vni 4097
IP 10.0.1.8 > 10.0.1.9: ICMP echo request ...
```

- বাইরের লেয়ার: `NODE1_IP → NODE2_IP`, UDP 4789 (VXLAN)। এটা আসল মেশিনের IP।
- ভেতরের লেয়ার: `10.0.1.x → 10.0.1.y`, ICMP। এটা কন্টেইনারের IP।
- এখানে প্যাকেটের ভেতরের ডেটা পড়া যায়, মানে overlay নিজে থেকে এনক্রিপ্টেড না। (Tailscale বাইরে থেকে এনক্রিপ্ট করে, কিন্তু `tailscale0` ইন্টারফেসে প্যাকেট খোলা অবস্থায় দেখা যায়।)

`Ctrl+C` দিয়ে বন্ধ করুন।

---

## ১০. Exercise ৫: Encrypted overlay

**NODE1:**
```bash
docker network create -d overlay --opt encrypted --attachable --opt com.docker.network.driver.mtu=1280 secure-net
```

**NODE1:**
```bash
docker network connect secure-net box1
```

**NODE2:**
```bash
docker network connect secure-net box2
```

**NODE2** (secure-net-এ box2-এর IP বের করুন):
```bash
docker inspect -f '{{(index .NetworkSettings.Networks "secure-net").IPAddress}}' box2
```

**NODE2** (ক্যাপচার চালু রাখুন, এবার `esp` ফিল্টার দিয়ে):
```bash
sudo tcpdump -ni tailscale0 esp
```

**NODE1** (`BOX2_SECURE_IP` = উপরে পাওয়া IP):
```bash
docker exec box1 ping -c 3 BOX2_SECURE_IP
```

NODE2-তে এমন দেখাবে:
```
IP NODE1_IP > NODE2_IP: ESP(spi=0x74dcec38,seq=0x3), length 140
```

- এবার VXLAN বা ICMP কিছুই দেখা যাচ্ছে না, শুধু `ESP`। পুরো প্যাকেট IPsec দিয়ে এনক্রিপ্টেড। ✅
- ESP হলো IP প্রোটোকল ৫০ (TCP বা UDP না)। তাই ফায়ারওয়াল বা সিকিউরিটি গ্রুপে আলাদা করে allow করতে হয়। ধাপ ৩-এর `ufw allow in on tailscale0` এটা আগেই করে দিয়েছে।
- `secure-net`-এ কন্টেইনারের নাম দিয়ে ping না-ও চলতে পারে, তাই এখানে IP ব্যবহার করেছি।

---

## ১১. Exercise ৬: একটা node বন্ধ হলে কী হয় (failover)

**NODE1** (NODE2-কে "drain" করুন, মানে NODE2-তে আর কোনো task চলবে না):
```bash
docker node ls
```

```bash
docker node update --availability drain NODE2_HOSTNAME
```

(`NODE2_HOSTNAME` = `docker node ls`-এ NODE2-এর HOSTNAME)

**NODE1:**
```bash
docker service ps web --filter desired-state=running
```

কয়েক সেকেন্ড পর দেখবেন দুইটা replica-ই NODE1-এ চলে এসেছে। NODE2-এর replica-টা Swarm নিজেই সরিয়ে এনেছে। ✅

**NODE1** (NODE2-কে আবার চালু করুন):
```bash
docker node update --availability active NODE2_HOSTNAME
```

> আসল দুর্ঘটনা দেখতে চাইলে স্টুডেন্ট **NODE2**-তে `sudo tailscale down` দিতে পারে। NODE1-এর `docker node ls`-এ NODE2 কিছুক্ষণ পর `Down` হয়ে যাবে, আর service NODE1-এ সরে আসবে। আবার জুড়তে **NODE2**-তে `sudo tailscale up` দিন।

---

## ১২. সব মুছে ফেলা

**NODE1:**
```bash
docker service rm web
```

**NODE1:**
```bash
docker rm -f box1
```

**NODE2:**
```bash
docker rm -f box2
```

**NODE2** (Swarm থেকে বেরিয়ে যাওয়া):
```bash
docker swarm leave
```

**NODE1** (Swarm পুরো ভেঙে দেওয়া, এতে network-গুলোও মুছে যায়):
```bash
docker swarm leave --force
```

---

## সমস্যা হলে

| সমস্যা | কারণ / সমাধান |
| --- | --- |
| `join` করতে গিয়ে timeout | `tailscale ping NODE1_IP` চলছে কিনা দেখুন। দুই পাশেই ধাপ ৩-এর ufw কমান্ড দিন। |
| `docker node ls`-এ NODE2 `Down` | NODE2-তে Docker আর Tailscale চলছে কিনা দেখুন (`tailscale status`)। |
| ping চলে কিন্তু `wget`/`curl` আটকে যায় | MTU সমস্যা। নেটওয়ার্ক মুছে `mtu=1280` দিয়ে আবার বানান। |
| NODE2-তে `network lab-net not found` | NODE1-এ বানানোর সময় `--attachable` দেননি। মুছে আবার বানান। |
| `This node is not a swarm manager` | `docker service` / `docker node` কমান্ড NODE2-তে চালিয়েছেন। NODE1-এ চালান। |
| স্টুডেন্ট Docker Desktop (Mac/Windows) ব্যবহার করছে | ওর মেশিনে একটা Ubuntu VM চালিয়ে সেখানে Docker আর Tailscale দিন। |
| encrypted network-এ ping চলে না | ESP (IP প্রোটোকল ৫০) আটকে যাচ্ছে। `sudo ufw allow in on tailscale0` দিন। |

---

## পরিশিষ্ট: এক PC-তে সিমুলেশন (স্টুডেন্ট ছাড়া)

এই রিপোর `compose.yaml` এক PC-তেই ৩টা Docker-in-Docker কন্টেইনার চালায়। এখানে ধরব:

- **NODE1** = `manager` কন্টেইনার, IP `172.30.0.10`
- **NODE2** = `worker-1` কন্টেইনার, IP `172.30.0.11`

উপরের কমান্ডগুলোই চলবে, শুধু তিনটা পরিবর্তন:

1. Tailscale লাগবে না (ধাপ ২–৩ বাদ দিন)।
2. **NODE1**-এর কমান্ডের আগে `docker exec manager` আর **NODE2**-এর কমান্ডের আগে `docker exec worker-1` বসাবেন।
3. `NODE1_IP` = `172.30.0.10`, `NODE2_IP` = `172.30.0.11`। `tcpdump`-এ `tailscale0`-এর জায়গায় `eth0` দেবেন।

**ল্যাব চালু করা** (রিপো ফোল্ডারে):
```bash
docker compose up -d
```

ভেতরের Docker চালু হতে ১০–২০ সেকেন্ড লাগে। চালু হয়েছে কিনা দেখতে:
```bash
docker exec manager docker info --format '{{.ServerVersion}}'
```

**Swarm init + join:**
```bash
docker exec manager docker swarm init --advertise-addr 172.30.0.10 --data-path-addr 172.30.0.10
```

```bash
TOKEN=$(docker exec manager docker swarm join-token -q worker); docker exec worker-1 docker swarm join --token $TOKEN 172.30.0.10:2377
```

**উদাহরণ (Exercise ১):**
```bash
docker exec manager docker network create -d overlay --attachable lab-net
```

```bash
docker exec manager docker run -d --name box1 --network lab-net alpine sleep 1d
```

```bash
docker exec worker-1 docker run -d --name box2 --network lab-net alpine sleep 1d
```

```bash
docker exec manager docker exec box1 ping -c 3 box2
```

**tcpdump (কন্টেইনারের ভেতরে আগে install করতে হবে):**
```bash
docker exec -it worker-1 sh -c "apk add -q tcpdump && tcpdump -ni eth0 udp port 4789"
```

**সব বন্ধ করা:**
```bash
docker compose down -v
```

> এই গাইডের কমান্ডগুলো এই সিমুলেশনে টেস্ট করা হয়েছে (Docker 29.10.2): init/join, overlay, দুই node-এর মধ্যে নাম দিয়ে ping, VIP আর `tasks.` DNS, routing mesh, VXLAN ক্যাপচার, encrypted overlay-এর ESP ক্যাপচার, আর drain দিয়ে failover। Tailscale অংশটা টেস্ট করা হয়নি।
