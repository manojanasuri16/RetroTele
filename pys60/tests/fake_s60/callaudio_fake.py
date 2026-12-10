"""Test double for callaudio.CallAudio (no sockets, no helper)."""


class CallAudio:
    instances = []

    def __init__(self):
        self.on_packet = None
        self.sent = []
        self.running = 0
        self.rx = 0
        self.tx = 0
        self.errors = 0
        self.last_error = u""
        self.relay = None
        self.on_state = None
        self.on_info = None
        self.muted = 0
        self.route = 1
        self.want_mute = 0
        self.want_route = 1
        self.want_video = 0
        self.video_active = 0
        self.peer_video = -1
        self.peer_asked = 0
        self.loss = 0
        self.want_rx = 0
        self.want_rxfwd = 0
        self.want_agc = 1
        self.route_failed = -1
        self.route_raises = 0
        self.bt_links = -1
        self.route_user = 0
        self.on_event = None
        self.ver = "277"
        CallAudio.instances.append(self)

    def start_relay(self, key, is_outgoing, connections, on_state, iap=0):
        self.relay = (key, is_outgoing, connections)
        self.on_state = on_state
        self.running = 1
        return 1

    def start_relay277(self, key, is_outgoing, connections, on_state, iap=0, on_signal=None):
        self.relay = (key, is_outgoing, connections)
        self.v277 = 1
        self.on_state = on_state
        self.on_signal = on_signal
        self.signals = []
        self.running = 1
        return 1

    def start_relay_v7(self, key, is_outgoing, connections, on_state, iap=0, on_signal=None):
        r = self.start_relay277(key, is_outgoing, connections, on_state, iap, on_signal)
        self.ver = "700"
        return r

    def send_signaling(self, data):
        self.signals.append(data)

    def helper_state(self, name):
        self.on_state(name)

    def set_mute(self, flag):
        self.want_mute = not not flag
        self.sent.append("M%d" % self.want_mute)

    def set_rx(self, flag):
        self.want_rx = not not flag
        self.sent.append("W%d" % self.want_rx)

    def set_rxfwd(self, flag):
        self.want_rxfwd = not not flag
        self.sent.append("H%d" % self.want_rxfwd)

    def set_video(self, flag):
        self.want_video = not not flag
        self.sent.append("V%d" % self.want_video)

    def set_route(self, n):
        if self.route_raises:
            raise IOError("route change failed (test)")
        self.want_route = n
        self.sent.append("R%d" % n)

    def set_btexp(self, flag):
        self.want_btexp = flag and 1 or 0
        self.sent.append("J%d" % self.want_btexp)

    def set_btmode(self, n):
        self.want_bt = n
        self.sent.append("X%d" % n)

    def bt_answer(self, text):
        self.sent.append("Y" + text)

    def set_agc(self, mode):
        self.want_agc = mode
        self.sent.append("A%d" % mode)

    def helper_info(self, muted, route):
        self.muted = muted
        self.route = route
        if self.on_info is not None:
            self.on_info()

    def start(self, on_packet, seconds=60):
        self.on_packet = on_packet
        self.running = 1

    def deliver(self, data):
        # the "helper" sends a packet to the app
        self.rx = self.rx + 1
        self.on_packet(data)

    def send(self, data):
        self.tx = self.tx + 1
        self.sent.append(data)

    def stop(self):
        self.running = 0
        self.on_state = None
        self.sent.append("Q")
