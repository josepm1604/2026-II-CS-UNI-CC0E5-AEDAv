#import "plantilla.typ": *
#show: presentacion.with(titulo: "Radix Tree")

// m(etiqueta, fin de palabra, ..hijos): la etiqueta va en la arista que llega al nodo.
#let m(et, fin, ..h) = (et: et, fin: fin, hijos: h.pos(), color: h.named().at("color", default: none))

#let colocar(t, prof, x) = {
  if t.hijos.len() == 0 { return (nodos: ((pos: (x, prof), t: t),), aristas: (), x: x + 1, raiz: (x, prof)) }
  let (nodos, aristas, raices) = ((), (), ())
  for h in t.hijos {
    let g = colocar(h, prof + 1, x)
    nodos += g.nodos
    aristas += g.aristas
    raices.push((g.raiz, h))
    x = g.x
  }
  let yo = ((raices.first().at(0).at(0) + raices.last().at(0).at(0)) / 2, prof)
  (nodos: nodos + ((pos: yo, t: t),), aristas: aristas + raices.map(((r, h)) => (yo, r, h)), x: x, raiz: yo)
}

#let trie(t, dx: 1.7, dy: 1.45, r: 0.26, tam: 13pt) = {
  let g = colocar(t, 0, 0)
  let mg = 0.75
  let px(p) = mg + p.at(0) * dx
  let py(p) = r + 0.1 + p.at(1) * dy
  let prof = calc.max(..g.nodos.map(q => q.pos.at(1)))
  lienzo(2 * mg + (g.x - 1) * dx, 2 * r + 0.3 + prof * dy,
    g.aristas.map(((a, b, h)) => {
      let c = if h.color == none { gris } else { h.color }
      (linea(px(a), py(a), px(b), py(b), color: c, grosor: if h.color == none { 1.2pt } else { 2.2pt }),
        place(top + left, dx: ((px(a) + px(b)) / 2 - 1.5) * 1cm, dy: ((py(a) + py(b)) / 2 - 0.4) * 1cm,
          box(width: 3cm, height: 0.8cm, align(center + horizon,
            box(fill: white, inset: (x: 3pt, y: 2pt), text(size: tam, font: mono, weight: "bold", fill: if h.color == none { tinta } else { c }, h.et))))))
    }),
    g.nodos.map(q => {
      let c = if q.t.color != none { q.t.color } else if q.t.fin { verde } else { tinta }
      nodo(px(q.pos), py(q.pos), "", r: r, color: c, fondo: if q.t.fin { c } else { white })
    }))
}

#let base = m("", false,
  m("ca", false, m("m", false, m("a", true), m("ino", true)), m("s", false, m("a", true), m("o", true))),
  m("sol", true))
#let leyenda = text(size: 13pt, fill: gris)[#box(baseline: 1pt, circle(radius: 4pt, fill: verde)) fin de palabra #h(0.5cm) #box(baseline: 1pt, circle(radius: 4pt, stroke: 1pt + tinta)) solo prefijo]

#portada[Radix Tree][Un árbol para textos donde la clave no se guarda en el nodo: se lee en el camino. También se conoce como _Patricia_ o trie comprimido.][
  #trie(base, dx: 2.4, dy: 1.5, tam: 15pt)
]

#lamina[Comparar textos enteros repite trabajo][
  #columnas(ancho: (1.1fr, 1fr))[
    En un `AVLTree` de textos, cada nodo visitado compara desde la primera letra:

    #align(center, table(columns: (auto, auto),
      [Comparación], [Letras miradas],
      [#raw("camino") con #raw("casa")], [c, a, m ≠ s],
      [#raw("camino") con #raw("cama")], [c, a, m, i ≠ a],
      [#raw("camino") con #raw("camino")], [c, a, m, i, n, o]))

    El prefijo «ca» se revisa tres veces.
  ][
    #clave[*Idea.* Guardar cada prefijo común *una sola vez* y avanzar por la palabra letra a letra, sin retroceder.]

    La búsqueda deja de depender de *cuántas* claves hay. Solo depende del largo $L$ de la clave buscada:

    - AVL: $O(L log n)$
    - Radix: $O(L)$
  ]
]

#lamina[Primero el _trie_: una letra por arista][
  #columnas(ancho: (1.15fr, 1fr), alinear: horizon)[
    #let l(c, fin, ..h) = m(c, fin, ..h)
    #align(center, trie(m("", false,
      l("c", false, l("a", false,
        l("m", false, l("a", true), l("i", false, l("n", false, l("o", true)))),
        l("s", false, l("a", true), l("o", true)))),
      l("s", false, l("o", false, l("l", true)))), dx: 1.8, dy: 1.35))
    #align(center, leyenda)
  ][
    Palabras: cama, camino, casa, caso, sol.

    - La raíz es el texto vacío.
    - Cada camino desde la raíz forma un prefijo.
    - Hace falta marcar el *fin de palabra*: «cam» está en el árbol, pero nadie la insertó.

    #clave(color: naranja)[*Defecto:* 14 nodos para 5 palabras. Las cadenas i–n–o y s–o–l no ofrecen ninguna decisión: solo gastan memoria y saltos.]
  ]
]

#lamina[Radix Tree: fundir las cadenas sin bifurcación][
  #columnas(ancho: (1.15fr, 1fr), alinear: horizon)[
    #align(center, trie(base, dx: 2.3, dy: 1.9, tam: 15pt))
    #align(center, leyenda)
  ][
    De 14 nodos a 9. Las aristas ahora llevan textos.

    #clave[*Invariantes*
      + Los hijos de un nodo empiezan con letras distintas.
      + Todo nodo que no es fin de palabra, salvo la raíz, tiene al menos dos hijos.]

    La segunda limita el tamaño: con $n$ claves hay *a lo sumo $2n$ nodos*, sin importar su longitud.
  ]
]

#lamina[Buscar: consumir la palabra arista por arista][
  #columnas(ancho: (1.15fr, 1fr), alinear: horizon)[
    #align(center, trie(m("", false,
      m("ca", false, m("m", false, m("a", true), m("ino", true, color: naranja), color: naranja), m("s", false, m("a", true), m("o", true)), color: naranja),
      m("sol", true)), dx: 2.3, dy: 1.9, tam: 15pt))
  ][
    *Buscar «camino»*
    + Raíz: la arista «ca» coincide. Queda «mino».
    + Arista «m» coincide. Queda «ino».
    + Arista «ino» coincide. No queda nada y el nodo es fin de palabra: *está*.

    *Tres formas de fallar*
    - «casi»: tras «cas» no hay hijo con «i».
    - «camión»: la arista «ino» difiere en la segunda letra.
    - «cam»: se consume toda, pero no es fin de palabra.
  ]
]

#lamina[Insertar sin dividir: tres casos directos][
  #grid(columns: (1fr, 1fr, 1fr), column-gutter: 0.7cm,
    [
      #rotulo(color: verde)[«carta»: rama nueva]
      #align(center, trie(m("", false, m("ca", false, m("m…", false), m("rta", true, color: verde), m("s…", false))), dx: 1.7, dy: 1.7))
      En «ca» no hay hijo con «r». Se cuelga una hoja con lo que falta.
    ], [
      #rotulo(color: verde)[«solar»: se prolonga]
      #align(center, trie(m("", false, m("sol", true, m("ar", true, color: verde))), dx: 1.7, dy: 1.7))
      La palabra «sol» se consume entera. Se cuelga «ar» y «sol» sigue siendo palabra.
    ], [
      #rotulo(color: verde)[«cam»: ya hay nodo]
      #align(center, trie(m("", false, m("ca", false, m("m", true, m("a", true), m("ino", true), color: verde), m("s…", false))), dx: 1.7, dy: 1.7))
      El camino existe. Solo se marca como fin de palabra.
    ])
]

#lamina[Insertar dividiendo: la arista coincide a medias][
  Insertar «soda» cuando existe la arista «sol». Coinciden en «so» y difieren en la tercera letra:
  #align(center, grid(columns: 5, column-gutter: 0.8cm, align: center + horizon,
    trie(m("", false, m("sol", true)), dy: 1.7, tam: 15pt), paso,
    trie(m("", false, m("so", false, m("l", true), color: naranja)), dy: 1.7, tam: 15pt), paso,
    trie(m("", false, m("so", false, m("da", true, color: verde), m("l", true), color: naranja)), dx: 2.0, dy: 1.7, tam: 15pt)))
  #v(0.2cm)
  #columnas(ancho: (1fr, 1.2fr))[
    + Crear un nodo intermedio con el prefijo común «so».
    + El nodo anterior baja y conserva «l», con todos sus hijos.
    + Colgar la hoja «da».
  ][
    ```cpp
    Count common = common_prefix(child->m_label, rest);
    if (common < child->m_label.size())
        child = split(child, common);
    ```
    #clave[Cuesta lo mismo que buscar. A diferencia de un `BTree`, la división *nunca se propaga* hacia arriba.]
  ]
]

#lamina[Eliminar: desmarcar y volver a fundir][
  Eliminar «camino» del árbol original:
  #align(center, grid(columns: 5, column-gutter: 0.5cm, align: center + horizon,
    trie(m("", false, m("ca", false, m("m", false, m("a", true), m("ino", true, color: rojo)), m("s…", false))), dx: 1.8, dy: 1.6), paso,
    trie(m("", false, m("ca", false, m("m", false, m("a", true), color: naranja), m("s…", false))), dx: 1.8, dy: 1.6), paso,
    trie(m("", false, m("ca", false, m("ma", true, color: verde), m("s…", false))), dx: 1.8, dy: 1.6)))
  #v(0.2cm)
  + Quitar la marca de fin de palabra.
  + Si el nodo no tiene hijos, eliminarlo. Si tiene uno solo, fundirlo con él.
  + Revisar al padre: si no es palabra y quedó con un solo hijo, fundirlos. Aquí «m» + «a» = «ma».

  Con dos o más hijos solo se desmarca: el nodo sigue siendo necesario para bifurcar.
]

#lamina[Lo que un hash no puede dar: consultas por prefijo][
  #columnas(ancho: (1.1fr, 1fr), alinear: horizon)[
    #align(center, trie(m("", false,
      m("ca", false, m("m", false, m("a", true, color: verde), m("ino", true, color: verde), color: verde), m("s", false, m("a", true, color: verde), m("o", true, color: verde), color: verde), color: naranja),
      m("sol", true)), dx: 2.2, dy: 1.8, tam: 15pt))
  ][
    *Autocompletar «ca»*
    + Bajar con «ca»: $O(L)$.
    + Recorrer ese subárbol: cama, camino, casa, caso.

    Si los hijos se guardan ordenados por letra, el resultado sale *en orden alfabético*.

    *Prefijo más largo*

    Recordar el último fin de palabra visto al bajar. Así eligen ruta los routers: entre 10.0.0.0/8 y 10.1.0.0/16, la dirección 10.1.2.3 usa la segunda.
  ]
]

#lamina[Cómo se compara][
  #table(columns: (1.4fr, 1fr, 1fr, 1.2fr),
    [Operación], [Radix Tree], [AVL de textos], [Tabla hash real],
    [Buscar o insertar], [$O(L)$], [$O(L log n)$], [$O(L)$ promedio],
    [Claves con un prefijo], [$O(L + s)$], [$O(L log n + s')$], [Recorre todo],
    [Recorrido ordenado], [Sí], [Sí], [No],
    [Peor caso garantizado], [Sí], [Sí], [No])
  #text(size: 13pt, fill: gris)[$s$: tamaño del subárbol del prefijo; $s'$: letras comparadas al recorrer los resultados. Elegir hijo cuenta como $O(1)$ porque el alfabeto es fijo.]
  #v(0.2cm)
  #columnas[
    *Conviene* con muchos prefijos compartidos: rutas de archivos, URL, direcciones IP, diccionarios.
  ][
    *No conviene* con claves cortas y muy distintas entre sí: no hay prefijos que ahorrar y quedan los punteros.
  ]
]

#lamina[En tu repositorio: un árbol de varios hijos][
  #columnas(ancho: (1.2fr, 1fr))[
    ```cpp
    template <typename R> struct RadixNode {
        using Child = std::unique_ptr<RadixNode>;
        std::string m_label;
        std::optional<R> m_ref;
        Array<ArrayTraits<Child>> m_children;
    };
    ```
    - `m_ref` vacío significa «solo prefijo»: no hace falta un booleano aparte.
    - `m_children` ordenado por la primera letra: búsqueda binaria y recorrido alfabético.
    - `std::unique_ptr` para los hijos, como en tu `RTreeNode`.
  ][
    - Archivo: `containers/trees/radixtree.h`.
    - Dibujo: `tree_view()` como `MultiwayTreeView`, igual que `BTree`.
    - Prueba con las cinco palabras de esta presentación.

    #clave(color: naranja)[*Cuidado con las tildes.* En UTF-8 «ó» ocupa dos bytes y una arista podría partirse en medio. Las búsquedas siguen siendo correctas; solo se vería mal al dibujar.]
  ]
]

#lamina[Comprueba que lo entendiste][
  + Dibuja el árbol tras insertar, en este orden: «test», «tesis», «te».
  + ¿Cambia la forma del árbol si se insertan en otro orden?
  + ¿Por qué un nodo que no es palabra ni raíz nunca queda con un solo hijo?

  #v(0.2cm)
  #line(length: 100%, stroke: 0.5pt + tenue)
  #columnas(ancho: (1.5fr, 1fr))[
    #text(size: 14.5pt)[
      *Respuestas*
      + A la derecha. «tesis» divide en «tes»; después «te» divide en «te» + «s».
      + No. La forma depende solo del conjunto de claves. Por eso no hay rotaciones ni un orden malo de llegada.
      + Porque se funde con su hijo: ese nodo no decide nada.
    ]
  ][
    #align(center, trie(m("", false, m("te", true, m("s", false, m("is", true), m("t", true)))), dx: 1.9, dy: 1.3))
  ]
]
