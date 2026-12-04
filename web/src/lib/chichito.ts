// Pedirle a Chichito (el ayudante de abajo a la derecha) que avise algo desde cualquier pantalla.

export interface AvisoChichito {
  titulo: string
  texto: string
  /** Lo que dice en voz alta (si no, el texto) */
  dice?: string
  /** Frase grabada con la voz de Chichito que se usa si está (si no, la voz del navegador dice `dice`) */
  grabada?: string
  /** Hablar aunque la voz de Chichito esté apagada (por ejemplo, la cocina) */
  forzarVoz?: boolean
  /** Segundos que queda el globo (0: hasta que lo cierren) */
  segundos?: number
}
export const EVENTO_CHICHITO = 'uv-chichito'
export function avisarChichito(a: AvisoChichito) {
  window.dispatchEvent(new CustomEvent<AvisoChichito>(EVENTO_CHICHITO, { detail: a }))
}
