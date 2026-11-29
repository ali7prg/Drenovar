"""Minimal glTF 2.0 (.gltf + .bin) reader/writer for the Tripo re-rig pipeline (numpy only)."""
import json, os, struct
import numpy as np

CT = {5126: np.float32, 5123: np.uint16, 5121: np.uint8, 5125: np.uint32}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


class Gltf:
    def __init__(self, path):
        self.path = path
        if path.lower().endswith(".glb"):
            data = open(path, "rb").read()
            magic, ver, total = struct.unpack_from("<III", data, 0)
            off = 12; self.blob = b""
            while off < total:
                ln, typ = struct.unpack_from("<II", data, off)
                chunk = data[off + 8: off + 8 + ln]
                if typ == 0x4E4F534A: self.g = json.loads(chunk)
                elif typ == 0x004E4942: self.blob = chunk
                off += 8 + ln
            return
        self.g = json.load(open(path))
        uri = self.g["buffers"][0]["uri"]
        self.blob = open(os.path.join(os.path.dirname(path), uri), "rb").read()

    def acc(self, i):
        a = self.g["accessors"][i]
        bv = self.g["bufferViews"][a["bufferView"]]
        off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        nc = NC[a["type"]]
        dt = CT[a["componentType"]]
        stride = bv.get("byteStride", 0)
        if stride and stride != nc * np.dtype(dt).itemsize:
            raw = np.frombuffer(self.blob, np.uint8, count=stride * a["count"], offset=off).reshape(a["count"], stride)
            arr = raw[:, : nc * np.dtype(dt).itemsize].copy().view(dt).reshape(a["count"], nc)
        else:
            arr = np.frombuffer(self.blob, dtype=dt, count=a["count"] * nc, offset=off).reshape(a["count"], nc)
        if a.get("normalized") and dt != np.float32:
            arr = arr.astype(np.float32) / np.iinfo(dt).max
        return arr if nc > 1 else arr[:, 0]


def quat_to_mat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def mat_to_quat(m):
    t = np.trace(m)
    if t > 0:
        s = np.sqrt(t + 1.0) * 2
        w = 0.25 * s; x = (m[2, 1] - m[1, 2]) / s; y = (m[0, 2] - m[2, 0]) / s; z = (m[1, 0] - m[0, 1]) / s
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = np.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2
        w = (m[2, 1] - m[1, 2]) / s; x = 0.25 * s; y = (m[0, 1] + m[1, 0]) / s; z = (m[0, 2] + m[2, 0]) / s
    elif m[1, 1] > m[2, 2]:
        s = np.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2
        w = (m[0, 2] - m[2, 0]) / s; x = (m[0, 1] + m[1, 0]) / s; y = 0.25 * s; z = (m[1, 2] + m[2, 1]) / s
    else:
        s = np.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2
        w = (m[1, 0] - m[0, 1]) / s; x = (m[0, 2] + m[2, 0]) / s; y = (m[1, 2] + m[2, 1]) / s; z = 0.25 * s
    q = np.array([x, y, z, w])
    return q / np.linalg.norm(q)


def trs(node):
    T = np.eye(4)
    t = node.get("translation", [0, 0, 0]); r = node.get("rotation", [0, 0, 0, 1]); s = node.get("scale", [1, 1, 1])
    T[:3, :3] = quat_to_mat(r) * np.array(s)[None, :]
    T[:3, 3] = t
    return T


class Skeleton:
    """Joint hierarchy of the first skin: names, parents (joint index or -1), rest local TRS, world matrices."""

    def __init__(self, gl: Gltf):
        g = gl.g
        self.gl = gl
        skin = g["skins"][0]
        self.joint_nodes = list(skin["joints"])
        self.names = [g["nodes"][j]["name"] for j in self.joint_nodes]
        self.index = {n: i for i, n in enumerate(self.names)}
        parent_of = {}
        for i, n in enumerate(g["nodes"]):
            for c in n.get("children", []):
                parent_of[c] = i
        self.node_parent = parent_of
        node_to_joint = {nd: i for i, nd in enumerate(self.joint_nodes)}
        self.parent = []
        for nd in self.joint_nodes:
            p = parent_of.get(nd)
            self.parent.append(node_to_joint.get(p, -1))
        # world matrix of the joints' non-joint ancestors (armature node)
        self.local = [trs(g["nodes"][nd]) for nd in self.joint_nodes]
        self.t = np.array([g["nodes"][nd].get("translation", [0, 0, 0]) for nd in self.joint_nodes], float)
        self.r = np.array([g["nodes"][nd].get("rotation", [0, 0, 0, 1]) for nd in self.joint_nodes], float)
        self.base = []
        for nd in self.joint_nodes:
            M = np.eye(4)
            p = parent_of.get(nd)
            while p is not None and p not in node_to_joint:
                M = trs(g["nodes"][p]) @ M
                p = parent_of.get(p)
            self.base.append(M)
        self.order = []
        seen = set()
        def visit(i):
            if i in seen: return
            if self.parent[i] >= 0: visit(self.parent[i])
            seen.add(i); self.order.append(i)
        for i in range(len(self.names)): visit(i)
        self.world = self.fk(self.t, self.r)
        self.children = [[] for _ in self.names]
        for i, p in enumerate(self.parent):
            if p >= 0: self.children[p].append(i)

    def fk(self, t, r):
        W = [None] * len(self.names)
        for i in self.order:
            L = np.eye(4); L[:3, :3] = quat_to_mat(r[i]); L[:3, 3] = t[i]
            W[i] = (W[self.parent[i]] if self.parent[i] >= 0 else self.base[i]) @ L
        return np.array(W)

    def head(self, name):
        return self.world[self.index[name]][:3, 3]


class Writer:
    """Accumulates buffer views/accessors into one .bin."""

    def __init__(self):
        self.bin = bytearray()
        self.views = []
        self.accessors = []

    def add(self, arr, kind, target=None, minmax=False, normalized=False):
        arr = np.ascontiguousarray(arr)
        comp = {np.dtype(np.float32): 5126, np.dtype(np.uint16): 5123, np.dtype(np.uint8): 5121, np.dtype(np.uint32): 5125}[arr.dtype]
        while len(self.bin) % 4: self.bin.append(0)
        view = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": arr.nbytes}
        if target: view["target"] = target
        self.bin += arr.tobytes()
        self.views.append(view)
        n = arr.shape[0]
        acc = {"bufferView": len(self.views) - 1, "componentType": comp, "count": n, "type": kind}
        if normalized: acc["normalized"] = True
        if minmax:
            a2 = arr.reshape(n, -1)
            acc["min"] = a2.min(0).tolist(); acc["max"] = a2.max(0).tolist()
        self.accessors.append(acc)
        return len(self.accessors) - 1
