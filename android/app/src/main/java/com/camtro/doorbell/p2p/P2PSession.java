package com.camtro.doorbell.p2p;

import org.json.JSONException;

import java.io.IOException;

public final class P2PSession {
    static {
        System.loadLibrary("VCTP2P");
    }

    public interface P2PClientCall {
        void p2pConnected(String peer, boolean direct);

        void p2pReceiveDataCall(String peer, byte[] data, int length) throws JSONException, IOException;
    }

    private native void cancel();

    private native void isEncrypt(int enabled);

    private native void run(String udid, String p2pServer, int p2pPort, String stunServer, int stunPort);

    public native void addListener(P2PClientCall listener);

    public native void connectToPeer(String peer);

    public native void disconnectToPeer(String peer);

    public native int getNatType();

    public native int getSpeed();

    public native void removeListener(P2PClientCall listener);

    public void loginP2P(String udid, String p2pServer, int p2pPort, String stunServer, int stunPort) {
        run(udid, p2pServer, p2pPort, stunServer, stunPort);
    }

    public void logoutP2P() {
        cancel();
    }

    public void setEncrypt(boolean enabled) {
        isEncrypt(enabled ? 1 : 0);
    }
}
