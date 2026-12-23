#import "plantilla.typ": *
#show: presentacion.with(titulo: "Skip List")

#let claves = (3, 7, 12, 19, 25, 31, 42)
#let alturas = (1, 2, 1, 3, 1, 2, 1)

// activos: flechas recorridas (nivel, origen); origen 0 es la cabecera. bajadas: (nivel, torre).
#let salto(claves, alturas, niveles: 3, activos: (), probadas: (), bajadas: (), colores: (:), sep: 2.0, h: 0.72) = {
  let torres = (niveles,) + alturas
  let total = torres.len()
  let w = 1.0
  let x(i) = 0.9 + i * sep
  let y(l) = (niveles - 1 - l) * h
  let partes = ()
  for l in range(niveles) {
    partes.push(texto(0.35, y(l) + h / 2, "N" + str(l), tam: 10pt, color: gris))
    let previo = 0
    for i in range(1, total + 1) {
      if i == total or torres.at(i) > l {
        let c = if (l, previo) in activos { naranja } else if (l, previo) in probadas { rojo } else { tenue.darken(12%) }
        let g = if c == naranja { 2.4pt } else if c == rojo { 1.6pt } else { 1.1pt }
        partes.push(flecha(x(previo) + w, y(l) + h / 2, x(i), y(l) + h / 2, color: c, grosor: g,
          trazo: if c == rojo { "dashed" } else { "solid" }))
        previo = i
      }
    }
    partes.push(caja(x(total), y(l), w, h, "NIL", color: tenue, tam: 10pt))
  }
  for i in range(total) {
    let nombre = if i == 0 { "H" } else { str(claves.at(i - 1)) }
    for l in range(torres.at(i)) {
      let col = colores.at(nombre, default: if (l, i) in bajadas { naranja } else { tinta })
      partes.push(caja(x(i), y(l), w, h, if l == 0 or i == 0 and l == niveles - 1 { nombre } else { "" }, color: col, tam: 12pt))
    }
  }
  lienzo(x(total) + w + 0.1, niveles * h + 0.1, partes)
}

#portada[Skip List][Una lista enlazada ordenada con carriles rápidos: busca en $O(log n)$ esperado, sin una sola rotación.][
  #salto(claves, alturas, activos: ((2, 0), (1, 4)), bajadas: ((2, 4), (1, 4)))
]

#lamina[En una lista enlazada, buscar obliga a pasar por todos][
  Tu `SortedLinkedList` mantiene el orden, pero solo sabe avanzar de uno en uno.

  #align(center)[
    #salto(claves, (1,) * 7, niveles: 1, activos: range(0, 6).map(i => (0, i)), colores: ("31": naranja))
  ]
  Llegar a 31 cuesta 6 saltos. Con un millón de claves, medio millón en promedio.

  #v(0.3cm)
  Con punteros adicionales que se salten a varios vecinos, bastarían 2:
  #align(center)[
    #salto(claves, alturas, activos: ((2, 0), (1, 4)), colores: ("31": naranja))
  ]
]

#lamina[Cada nodo es una torre; cada nivel es una lista ordenada][
  #align(center, salto(claves, alturas))
  #v(0.2cm)
  #columnas[
    - *Nivel 0*: contiene todas las claves.
    - *Nivel k*: es un subconjunto del nivel $k - 1$.
    - *H*: cabecera sin clave, tan alta como la torre mayor.
  ][
    #clave[*Invariante.* Si una clave está en el nivel k, también está en todos los inferiores. Y en cada nivel las claves van en orden creciente.]
  ]
]

#lamina[La altura de cada torre se decide lanzando una moneda][
  #columnas(ancho: (1.1fr, 1fr))[
    Al insertar, la torre empieza en 1 y crece mientras salga cara.

    #let fila(k, cant) = {
      (texto(0.6, 0.45 + (5 - k) * 0.95, "N" + str(k - 1), color: gris),
        caja(1.3, 0.1 + (5 - k) * 0.95, cant * 0.52, 0.68, str(cant), color: azul))
    }
    #lienzo(10, 5, ..range(1, 6).map(k => fila(k, calc.div-euclid(16, calc.pow(2, k - 1)))))

    #text(size: 13pt, fill: gris)[Nodos esperados por nivel con n = 16 y p = 1/2.]
  ][
    - Probabilidad de alcanzar el nivel k: $1 \/ 2^k$.
    - Niveles útiles: alrededor de $log_2 n$.
    - Punteros totales: $n + n/2 + n/4 + ... < 2n$.

    #clave[El azar reemplaza al rebalanceo. No importa en qué orden lleguen los datos: insertar 1, 2, 3, … no degenera la estructura, como sí ocurre en un `BinaryTree`.]
  ]
]

#lamina[Buscar 31: avanzar si no me paso, bajar si me paso][
  #let fila(n, dibujo, nota) = grid(columns: (16.7cm, 1fr), column-gutter: 0.4cm, align: horizon,
    scale(88%, origin: left, reflow: true, dibujo), text(size: 14pt)[*#n.* #nota])
  #fila(1, salto(claves, alturas, activos: ((2, 0),), colores: ("19": naranja)))[N2: 19 < 31, avanzo a 19.]
  #v(0.25cm)
  #fila(2, salto(claves, alturas, activos: ((2, 0),), probadas: ((2, 4), (1, 4)), bajadas: ((2, 4), (1, 4), (0, 4))))[N2 da NIL y N1 da 31, que no es menor: bajo dos veces.]
  #v(0.25cm)
  #fila(3, salto(claves, alturas, activos: ((2, 0), (0, 4)), probadas: ((0, 5),), colores: ("31": verde, "25": naranja)))[N0: avanzo a 25. El siguiente ya no es menor: es el candidato, y es 31.]

  #v(0.15cm)
  #text(size: 13pt, fill: gris)[Naranja: avance. Rojo punteado: comparación que obliga a bajar.]
]

#lamina[Se detiene en el predecesor, no en la clave][
  #columnas(ancho: (1.25fr, 1fr))[
    ```cpp
    NodePtr node = m_head;
    for (Index level = m_level; level-- > 0;)
        while (NodePtr next = node->next(level)) {
            if (!m_comp(next->getValue(), key)) break;
            node = next;
        }
    return node->next(0);
    ```
    - Si el resultado es equivalente a la clave, está.
    - Si no, es el primer elemento mayor: `lower_bound` sale gratis.
  ][
    *¿Por qué no parar al ver 31 en N1?*

    Porque insertar y eliminar necesitan el *predecesor en cada nivel*, y así las tres operaciones comparten el mismo recorrido.

    #clave(color: naranja)[La búsqueda dibuja una escalera: a la derecha y hacia abajo, nunca a la izquierda ni hacia arriba.]
  ]
]

#lamina[Insertar 28, paso 1: recordar dónde bajé][
  #align(center, salto(claves, alturas, activos: ((2, 0), (0, 4)), bajadas: ((2, 4), (1, 4), (0, 5))))
  #v(0.2cm)
  #columnas[
    El recorrido es el de buscar 28, pero anoto el último nodo visitado en cada nivel:

    #table(columns: (auto, 1fr, 1fr),
      [Nivel], [`prev[nivel]`], [Su siguiente],
      [N2], [19], [NIL],
      [N1], [19], [31],
      [N0], [25], [31])
  ][
    Lanzo la moneda: *cara, cruz* → altura 2.

    El nodo nuevo participará en N0 y N1. El nivel N2 no se toca.

    #clave[Si la altura supera el nivel actual, los niveles nuevos tienen a la cabecera H como predecesor.]
  ]
]

#lamina[Insertar 28, paso 2: enlazar nivel por nivel][
  #let c2 = (3, 7, 12, 19, 25, 28, 31, 42)
  #let a2 = (1, 2, 1, 3, 1, 2, 2, 1)
  #align(center, salto(c2, a2, activos: ((1, 4), (1, 6), (0, 5), (0, 6)), colores: ("28": verde)))
  #v(0.2cm)
  #columnas(ancho: (1.2fr, 1fr))[
    ```cpp
    for (Index level = 0; level < height; ++level) {
        node->next(level) = prev[level]->next(level);
        prev[level]->next(level) = node;
    }
    ```
    Es la inserción de `LinkedList`, repetida una vez por nivel.
  ][
    - Cambian 4 punteros: 2 por nivel.
    - Ningún otro nodo se entera: no hay rotaciones ni divisiones que suban hacia la raíz.
    - El orden importa: primero el nuevo apunta a su siguiente; después el anterior apunta al nuevo.
  ]
]

#lamina[Eliminar 19: puentear la torre en todos sus niveles][
  #rotulo[Antes]
  #align(center, salto(claves, alturas, activos: ((2, 0), (1, 2), (0, 3)), colores: ("19": rojo)))
  #rotulo[Después]
  #let c2 = (3, 7, 12, 25, 31, 42)
  #let a2 = (1, 2, 1, 1, 2, 1)
  #align(center, salto(c2, a2, activos: ((1, 2), (0, 3)), sep: 2.25))
  #v(0.1cm)
  - Predecesores: H en N2, 7 en N1, 12 en N0. Cada uno hereda el siguiente de 19.
  - N2 quedó vacío: `m_level` baja de 3 a 2.
]

#lamina[Un rango es una búsqueda más un paseo por el nivel 0][
  `range(12, 31)`:
  #align(center, salto(claves, alturas, activos: ((1, 0), (0, 3), (0, 4), (0, 5)), colores: ("12": verde, "19": verde, "25": verde, "31": verde), bajadas: ((1, 2),)))
  #v(0.2cm)
  #columnas[
    + `lower_bound(12)`: $O(log n)$.
    + Avanzar por N0 mientras la clave no supere 31: $O(k)$.
  ][
    #clave[Es la misma idea que las *hojas enlazadas* de tu `BPlusTree`: bajar una vez y luego caminar en horizontal.]
  ]
]

#lamina[Rinde como un AVL en promedio, con código más corto][
  #table(columns: (1.4fr, 1.2fr, 1.2fr, 1.2fr),
    [Operación], [Skip List], [AVL], [Lista ordenada],
    [Buscar], [$O(log n)$ esperado], [$O(log n)$], [$O(n)$],
    [Insertar o eliminar], [$O(log n)$ esperado], [$O(log n)$], [$O(n)$],
    [Rango de k claves], [$O(log n + k)$], [$O(log n + k)$], [$O(n)$],
    [Peor caso], [$O(n)$, improbable], [$O(log n)$], [$O(n)$],
    [Punteros por nodo], [2 en promedio], [2 hijos + padre], [1])
  #v(0.2cm)
  #columnas[
    *Conviene* para acceso concurrente, porque los cambios son locales, y como tabla en memoria. La usan los _sorted sets_ de Redis y la memtable de LevelDB.
  ][
    *No conviene* si necesitas garantía de peor caso, o en disco: cada salto cae en una dirección distinta, mientras un B+ lee páginas completas.
  ]
]

#lamina[En tu repositorio: una lista con un arreglo de siguientes][
  #columnas(ancho: (1.25fr, 1fr))[
    ```cpp
    template <typename T, typename R = Ref>
    class SkipNode : public GeneralNode<T, R> {
        Array<ArrayTraits<SkipNode*>> m_next;
    };

    template <typename T, typename C = std::less<T>>
    using SkipListOf = SkipList<SkipListTraits<T, C>>;
    ```
    - Archivo: `containers/lists/skiplist.h`.
    - Mixins: `ForwardSearchTraversalOps`, porque solo avanza.
    - Con `lower_bound`, `upper_bound` y `range` cumple el concept `RangeQueryable`.
  ][
    *Orden para implementarla*
    + Nodo, cabecera e iterador por N0.
    + Búsqueda de predecesores.
    + `insert` y `remove` sobre ella.
    + `range` y dibujo por niveles.

    #clave(color: naranja)[*Para probar:* fija la semilla del generador. Así una falla se repite siempre igual.]
  ]
]

#lamina[Comprueba que lo entendiste][
  + Sobre la lista original, ¿qué predecesores se anotan al insertar 10 con altura 3?
  + ¿Qué pasaría si todas las torres tuvieran altura 1? ¿Y si todas tuvieran la misma altura?
  + ¿Por qué no se corrige la altura de los vecinos al eliminar un nodo?

  #v(0.5cm)
  #line(length: 100%, stroke: 0.5pt + tenue)
  #text(size: 14pt)[
    *Respuestas*
    + N2: H (su siguiente es 19). N1: 7. N0: 7.
    + En ambos casos la búsqueda es $O(n)$: sin niveles que omitan nodos no hay atajos.
    + Porque cada altura se sorteó de forma independiente; quitar una no altera la distribución de las demás.
  ]
]
