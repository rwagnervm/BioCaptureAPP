package ai.tech5.finger.utils;

import android.util.Log;

import ai.tech5.sdk.abis.T5AirSnap.SgmRectImage;
import ai.tech5.sdk.abis.T5AirSnap.T5AirSnap;

public class GetNistQualityThread implements Runnable {
    private SgmRectImage m_rect = null;
    private int m_nistQuality = -1;
    private T5AirSnap m_cellSdk = null;

    public GetNistQualityThread(T5AirSnap airSnap, SgmRectImage rect) {
        m_cellSdk = airSnap;
        m_rect = rect;
    }

    /** NFIQ2 (0..100) ou -1 se o cálculo falhou. */
    public int getNistQuality() {
        return m_nistQuality;
    }

    public int getFingerPos() {
        return (m_rect != null) ? m_rect.pos : 0;
    }

    @Override
    public void run() {
        try {
            if (m_rect != null) {
                // O SDK tem duas funções NIST; medido no aparelho (S23, 18/11/2026):
                //  - getNistFingerImageQuality  -> NFIQ 1 em porcentagem (100, 80, ...: múltiplos de 20);
                //  - getNistFingerImageQuality2 -> NFIQ2 de fato (0..100, ex.: 64, 71, 81).
                // O exemplo original do Tech5 usava a primeira para o "nist2Quality".
                // Byte novo (não o cache de Byte.valueOf): o nativo grava o resultado neste objeto.
                Byte nfiq2 = new Byte((byte) 0);
                int rc = m_cellSdk.getNistFingerImageQuality2(m_rect.image, m_rect.width, m_rect.height, nfiq2);
                Log.d("T5Nfiq", "pos=" + m_rect.pos + " NFIQ2 rc=" + rc + " value=" + (nfiq2 & 0xFF));
                if (rc == 0) {
                    m_nistQuality = nfiq2 & 0xFF;
                }
            }
        } catch (Exception ex) {
            Log.e("T5Nfiq", "Falha ao calcular NFIQ2", ex);
        }
    }
}
