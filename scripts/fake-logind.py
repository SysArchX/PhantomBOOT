#!/usr/bin/env python3
# fake-logind.py — mini implementacao de org.freedesktop.login1 para ambientes
# sem systemd como PID 1 (ex.: chroot no Android). Permite ao KWin (Plasma
# Mobile) obter uma sessao logind e abrir /dev/dri/card0 via TakeDevice.
import os, sys, dbus, dbus.service, dbus.mainloop.glib
from gi.repository import GLib
import dbus.types

BUS_NAME = "org.freedesktop.login1"
MANAGER_PATH = "/org/freedesktop/login1"
SESSION_ID = "auto"
SESSION_PATH = "/org/freedesktop/login1/session/auto"
SEAT_ID = "seat0"
SEAT_PATH = "/org/freedesktop/login1/seat/seat0"

def log(msg):
    sys.stderr.write("fake-logind: %s\n" % msg)
    sys.stderr.flush()

class FakeSession(dbus.service.Object):
    def __init__(self, bus):
        super().__init__(bus, SESSION_PATH)
        self._active = True
        self._seat_id = SEAT_ID
        self._seat_path = SEAT_PATH
        self._vtnr = 1
        self._master_fds = {}

    @dbus.service.method("org.freedesktop.login1.Session", in_signature="", out_signature="")
    def Activate(self):
        self._active = True
        return

    @dbus.service.method("org.freedesktop.login1.Session", in_signature="b", out_signature="")
    def TakeControl(self, force):
        return

    @dbus.service.method("org.freedesktop.login1.Session", in_signature="", out_signature="")
    def ReleaseControl(self):
        return

    @dbus.service.method("org.freedesktop.login1.Session", in_signature="uu", out_signature="h")
    def TakeDevice(self, major, minor):
        dev_path = None
        for root, dirs, files in os.walk("/dev"):
            for f in files:
                fp = os.path.join(root, f)
                try:
                    st = os.stat(fp)
                    if os.major(st.st_rdev) == major and os.minor(st.st_rdev) == minor:
                        dev_path = fp
                        break
                except Exception:
                    pass
            if dev_path:
                break
        if dev_path is None:
            if major == 226:
                dev_path = "/dev/dri/card0"
            else:
                dev_path = "/dev/dri/card0"
        key = (int(major), int(minor))
        # Reusa fd master ja adquirido para o mesmo dispositivo.
        if key in self._master_fds:
            try:
                newfd = os.dup(self._master_fds[key])
                log("TakeDevice %d:%d -> %s (fd reusado)" % (major, minor, dev_path))
                return dbus.types.UnixFd(newfd)
            except Exception as e:
                log("dup falhou %s: %s" % (dev_path, e))
        fd = os.open(dev_path, os.O_RDWR | os.O_CLOEXEC)
        # Torna este fd o DRM master, para que o KWin possa autenticar
        # seu proprio fd via drmAuthMagic (exige um master ativo).
        if major == 226:
            try:
                import fcntl
                DRM_IOCTL_SET_MASTER = 0x641e  # _IO('d', 0x1e)
                DRM_IOCTL_DROP_MASTER = 0x641f  # _IO('d', 0x1f)
                try:
                    fcntl.ioctl(fd, DRM_IOCTL_SET_MASTER)
                    log("SET_MASTER ok on %s" % dev_path)
                except OSError as e:
                    log("SET_MASTER falhou em %s: %s; tentando DROP+SET" % (dev_path, e))
                    try:
                        fcntl.ioctl(fd, DRM_IOCTL_DROP_MASTER)
                    except Exception:
                        pass
                    fcntl.ioctl(fd, DRM_IOCTL_SET_MASTER)
                    log("SET_MASTER ok (apos drop) on %s" % dev_path)
                self._master_fds[key] = fd
            except Exception as e:
                log("SET_MASTER falhou em %s: %s (seguindo com fd nao-master)" % (dev_path, e))
                self._master_fds[key] = fd
        else:
            self._master_fds[key] = fd
        return dbus.types.UnixFd(fd)

    @dbus.service.method("org.freedesktop.login1.Session", in_signature="uu", out_signature="")
    def ReleaseDevice(self, major, minor):
        return

    @dbus.service.method("org.freedesktop.login1.Session", in_signature="u", out_signature="")
    def SwitchTo(self, terminal):
        return

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, interface_name, property_name):
        if interface_name == "org.freedesktop.login1.Session":
            props = {
                "Id": SESSION_ID,
                "Active": dbus.Boolean(self._active),
                "VTNr": dbus.UInt32(self._vtnr),
                "Seat": (self._seat_id, dbus.ObjectPath(self._seat_path)),
                "Type": "wayland",
                "Class": "user",
                "State": "active",
                "Name": "user",
                "Desktop": "KDE",
                "Remote": dbus.Boolean(False),
                "RemoteHost": "",
                "RemoteUser": "",
            }
            if property_name in props:
                return props[property_name]
        raise dbus.exceptions.DBusException("Unknown property", name="org.freedesktop.DBus.Error.InvalidArgs")

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface_name):
        if interface_name == "org.freedesktop.login1.Session":
            return {
                "Id": SESSION_ID,
                "Active": dbus.Boolean(self._active),
                "VTNr": dbus.UInt32(self._vtnr),
                "Seat": (self._seat_id, dbus.ObjectPath(self._seat_path)),
                "Type": "wayland",
                "Class": "user",
                "State": "active",
                "Name": "user",
                "Desktop": "KDE",
                "Remote": dbus.Boolean(False),
                "RemoteHost": "",
                "RemoteUser": "",
            }
        return {}

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ssv", out_signature="")
    def Set(self, interface_name, property_name, value):
        return

    @dbus.service.signal("org.freedesktop.login1.Session", signature="uus")
    def PauseDevice(self, major, minor, typ):
        pass

    @dbus.service.signal("org.freedesktop.login1.Session", signature="uuh")
    def ResumeDevice(self, major, minor, fd):
        pass

class FakeSeat(dbus.service.Object):
    def __init__(self, bus):
        super().__init__(bus, SEAT_PATH)

    @dbus.service.method("org.freedesktop.login1.Seat", in_signature="u", out_signature="")
    def SwitchTo(self, terminal):
        return

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, interface_name, property_name):
        if interface_name == "org.freedesktop.login1.Seat":
            if property_name == "Id":
                return SEAT_ID
            if property_name == "ActiveSession":
                return (SESSION_ID, dbus.ObjectPath(SESSION_PATH))
        raise dbus.exceptions.DBusException("Unknown property", name="org.freedesktop.DBus.Error.InvalidArgs")

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface_name):
        if interface_name == "org.freedesktop.login1.Seat":
            return {"Id": SEAT_ID, "ActiveSession": (SESSION_ID, dbus.ObjectPath(SESSION_PATH))}
        return {}

class FakeManager(dbus.service.Object):
    def __init__(self, bus, session):
        super().__init__(bus, MANAGER_PATH)
        self._session = session

    @dbus.service.method("org.freedesktop.login1.Manager", in_signature="s", out_signature="o")
    def GetSession(self, session_id):
        return dbus.ObjectPath(SESSION_PATH)

    @dbus.service.method("org.freedesktop.login1.Manager", in_signature="u", out_signature="o")
    def GetSessionByPID(self, pid):
        return dbus.ObjectPath(SESSION_PATH)

    @dbus.service.method("org.freedesktop.login1.Manager", in_signature="", out_signature="a(sousuu)")
    def ListSessions(self):
        return [(SESSION_ID, dbus.ObjectPath(SESSION_PATH), "user", dbus.UInt32(1000), SEAT_ID, dbus.UInt32(1))]

    @dbus.service.method("org.freedesktop.login1.Manager", in_signature="s", out_signature="o")
    def GetSeat(self, seat_id):
        return dbus.ObjectPath(SEAT_PATH)

    @dbus.service.method("org.freedesktop.login1.Manager", in_signature="u", out_signature="b")
    def CanReboot(self):
        return False

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, interface_name, property_name):
        return None

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface_name):
        return {}

def main():
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    name = dbus.service.BusName(BUS_NAME, bus, allow_replacement=True, replace_existing=True)
    session = FakeSession(bus)
    seat = FakeSeat(bus)
    manager = FakeManager(bus, session)
    print("Fake logind running", flush=True)
    log("Fake logind running (bus=%s)" % BUS_NAME)
    loop = GLib.MainLoop()
    loop.run()

if __name__ == "__main__":
    main()
