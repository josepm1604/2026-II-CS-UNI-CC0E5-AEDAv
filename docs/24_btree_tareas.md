# BTree: tareas explicadas, con métodos y líneas

Rutas relativas a `containers/` salvo las de `demos/`.

---

## 1. Constructor copia

**Qué es:** crea un árbol nuevo e independiente con el mismo contenido. Si después cambias uno, el otro no se entera.

**Métodos:**

| Método | Dónde | Qué hace |
|---|---|---|
| `BTree(const BTree& other)` | `trees/BTree.h:85` | el constructor de copia del árbol |
| `BTree(Index order)` | `trees/BTree.h:79` | crea el árbol vacío del que parte la copia |
| `BTreePage(const BTreePage& other)` | `trees/BTreePage.h:330` | copia una página **y todas sus subpáginas** |
| `adopt(...)` | `trees/BTreePage.h:99` | hace que cada copia apunte a su nuevo padre |
| `BTreePage::swap` | `trees/BTreePage.h:346` | mete la copia dentro de `m_root` |

**Cómo funciona:**

1. `: BTree(other.order())` crea un árbol vacío del mismo orden.
2. `lock_guard lock(other.m_mutex)` bloquea el original para que nadie lo cambie a mitad de la copia.
3. `Page copy(other.m_root)` llama a `BTreePage(const BTreePage&)`, que:
   - copia las claves (`m_keys`),
   - para cada hijo hace `make_unique<BTreePage>(*hijo)`, que vuelve a llamar a este mismo constructor (es una copia **recursiva**),
   - hace `adopt(...)` para que la copia tenga como padre a la página nueva y no a la original.
4. `m_root.swap(copy)` deja la copia en `m_root`. La raíz vacía del paso 1 queda en `copy` y se destruye sola.
5. Por último copia `m_size`.

`BTreePage& operator=(const BTreePage&) = delete` (justo debajo del constructor de copia) prohíbe asignar páginas, porque arreglar los `m_parent` en una asignación sería confuso. Solo se permite copiar construyendo o intercambiando con `swap`.

---

## 2. Move constructor (y asignación)

**Qué es:** pasa el contenido de un árbol a otro **sin copiar nada**. Solo intercambia punteros, así que cuesta O(1).

**Métodos:**

| Método | Dónde | Qué hace |
|---|---|---|
| `BTree(BTree&& other) noexcept` | `trees/BTree.h:93` | constructor de movimiento |
| `operator=(BTree other) noexcept` | `trees/BTree.h:96` | asignación por copia **o** movimiento (copy-and-swap) |
| `BTree::swap` | `trees/BTree.h:102` | intercambia raíz y tamaño con los dos mutex tomados |
| `BTreePage::swap` | `trees/BTreePage.h:346` | intercambia los arreglos y repara los `m_parent` |
| `static_assert(NothrowMovable<...>)` | `demos/DemoBTree.cpp:34` | comprueba en compilación que el move no lanza |

**Cómo funciona:**

- **Move:** crea un árbol vacío y hace `swap(other)`. Este árbol se queda con todo y `other` queda vacío pero válido.
- **Asignación:** el parámetro va **por valor**. Con `a = b` se construye `other` copiando `b`; con `a = std::move(b)`, moviéndolo. Después, `swap(other)`, y al salir de la función `other` destruye el contenido viejo de `a`.
- **`swap`:**
  - `if (this == &other) return;` evita bloquear dos veces el mismo mutex.
  - `std::scoped_lock lock(this->m_mutex, other.m_mutex)` bloquea los dos sin deadlock.
  - `m_root.swap(other.m_root)` intercambia los arreglos y luego llama a `adopt_children()` en las dos páginas, para que los hijos apunten a su nuevo padre.
- **`noexcept`:** gracias a esto, `std::vector<BTree>` mueve los árboles en lugar de copiarlos.

---

## 3. Destructor seguro

**Qué es:** cuando el árbol muere se libera toda la memoria, sin fugas ni doble liberación, **sin escribir ningún destructor**. Es la "regla del cero".

**Dónde está la responsabilidad:**

| Pieza | Dónde | Papel |
|---|---|---|
| `Page m_root` | `trees/BTree.h` (miembro privado) | la raíz va por valor y muere con el árbol |
| `using OwnedPage = std::unique_ptr<BTreePage>` | `trees/BTreePage.h:55` | cada página es **dueña** de sus hijas |
| `Pages m_pages` / `Keys m_keys` | `trees/BTreePage.h` (miembros) | arreglos `Array` de hijos y de claves |
| `PagePtr m_parent` | `trees/BTreePage.h:95` | puntero crudo que **solo observa**: nunca se borra |
| `~Array() { delete[] m_data; }` | `lists/array.h` | el único `delete` real de todo el árbol |
| `reset()` | `trees/BTreePage.h:340` | libera las hijas a mano (lo usa `BTree::clear`) |

**Cómo funciona la cascada:**

```
~BTree (generado)
 └─ destruye m_root → ~BTreePage (generado)
     ├─ destruye m_pages → ~Array → delete[] → ~unique_ptr de cada hija
     │                                         └─ delete hija → ~BTreePage → ... (recursivo)
     └─ destruye m_keys → ~Array → delete[] de las claves
```

- Cada página tiene **un solo dueño** (su padre o el `BTree`), así que nada se libera dos veces.
- `m_parent` no se borra porque no es dueño. Si lo borraras, el padre se liberaría dos veces.
- La recursión llega como mucho a la altura del árbol, que es logarítmica, así que no hay riesgo de desbordar la pila.

---

## 4. Traits

**Qué es:** una "ficha" con los tipos que configuran el árbol. `BTree` no decide nada por sí mismo: se lo pregunta a la ficha.

**Piezas:**

| Pieza | Dónde | Qué hace |
|---|---|---|
| `struct BTreeTraits<T, Comparator, Order, R>` | `core/traits.h:251` | la ficha concreta |
| `concept BTreeTraitsConcept` | `core/traits.h:67` | qué debe traer una ficha válida |
| `concept BTreePageConcept` | `trees/BTreePage.h:19` | qué debe saber hacer una página |
| `requires ...` en la clase | `trees/BTree.h:25` | el árbol exige ambos concepts |
| `using BTreeOf = ...` | `aliases.h:69` | atajo: `BTreeOf<int>` |
| `static_assert(BTreePageConcept<...>)` | `demos/DemoBTree.cpp:36` | lo comprueba en compilación |

**Qué contiene `BTreeTraits`:**

| Nombre | Para qué |
|---|---|
| `value_type`, `ref_type` | tipo de la clave y del dato asociado |
| `Compare` | comparador (`std::less` por defecto) |
| `Node = GeneralNode<T, R>` | cada casilla de una página: clave + ref |
| `Index = Offset` | posiciones con signo, para poder calcular `pos - 1` |
| `Storage<E> = Array<...>` | dónde guarda la página sus claves y sus hijas |
| `Page = BTreePage<BTreeTraits>` | la clase de página |
| `Iterator<P, Orden, Reverse>` y los 4 alias | los tipos de iterador |
| `order` | orden por defecto (3) |

`requires ComparatorFor<...> && (Order >= 3)` hace que un comparador inválido o un orden menor que 3 **no compilen**.

---

## 5. Cambiar typedef a using

**Qué es:** sustituir `typedef A B;` por `using B = A;`. Hacen lo mismo, pero `using` se lee de izquierda a derecha y **admite plantillas**, cosa que `typedef` no puede.

**Dónde se ve:**

- `trees/BTree.h:30-42`: `using value_type = ...`, `using Page = ...`, y `template <...> using Traversal = ...`, que es una plantilla.
- `trees/BTreePage.h:48-60`: `using OwnedPage`, `using Keys`, y `template <typename Self> using PtrFor = ...`.
- `core/traits.h:251` y siguientes: `template <typename E> using Storage = ...` y `template <...> using Iterator = ...`.

**Estado:** ya está hecho. No queda ningún `typedef` en `BTree.h`, `BTreePage.h` ni `traits.h`.

---

## 6. Concurrencia

**Qué es:** varios hilos pueden usar el mismo árbol a la vez sin corromperlo.

**Piezas:**

| Pieza | Dónde | Qué hace |
|---|---|---|
| `class LockableOp` → `mutable std::recursive_mutex m_mutex` | `core/traversalops.h:37-42` | el mutex, heredado por el árbol |
| `LockableOp(const LockableOp&) {}` | `core/traversalops.h` (misma clase) | al copiar el árbol, **no** se copia el mutex |
| `lock_guard` en cada operación | `trees/BTree.h:111` (`insert`), `:120` (`try_insert`), `:132` (`remove`), `:140` (`find`), `:147` (`find_ref`), `:154` (`contains`), `:160` (`clear`), `:167` (`size`), `:175` (`height`), `:212` (`range`) | bloquea mientras dura la operación |
| `scoped_lock` de dos mutex | `trees/BTree.h:104` (`swap`) | bloquea dos árboles sin deadlock |
| `LockedTraversal::run` | `core/traversalops.h` (~línea 60) | `call`, `FirstThat` y `ApplyFunction` recorren con el mutex tomado |
| `TestBTreeRace` | `demos/DemoBTree.cpp:148` | la prueba |

**Detalles:**

- **¿Por qué recursivo?** Si dentro de `tree.call(f)` la función `f` llama a `tree.contains(x)`, el mismo hilo vuelve a pedir el mutex. Un mutex normal se bloquearía a sí mismo; el recursivo lo permite.
- **`find` y `find_ref` devuelven copias** (`std::optional<value_type>`), no punteros. Si devolvieran un puntero, otro hilo podría borrar el nodo justo después de soltar el mutex.
- **`internal_insert`** (`trees/BTree.h:49`) es la versión **sin** mutex. La usan `insert` y `try_insert` después de bloquear, para no repetir código.
- **Aviso:** `begin()` y `lower_bound()` **no** bloquean (lo dice su comentario). Para recorrer mientras otros hilos escriben hay que usar `call` o `range`.

**La prueba (`TestBTreeRace`):**

1. Varios hilos hacen `try_insert` de las mismas 20000 claves. Comprueba que cada clave tiene **exactamente un ganador**.
2. Dos hilos lectores recorren el árbol con `call` mientras otros hilos insertan y borran. Si un lector ve el orden roto, llama a `std::terminate()`. Al final comprueba el estado exacto del árbol.

---

## 7. Persistencia

**Qué es:** guardar el árbol en un archivo y volver a leerlo.

**Métodos:**

| Método | Dónde | Qué hace |
|---|---|---|
| `save(path)` | `core/traversalops.h:213` | escribe `[(valor,ref),...]` |
| `load(path)` | `core/traversalops.h:224` | lo lee; si el texto es inválido **no cambia nada** |
| `save_records(path)` | `core/traversalops.h:234` | una línea `ref valor` por elemento |
| `load_records(path)` | `core/traversalops.h:248` | lee esas líneas; ignora las vacías y las que empiezan con `#` |
| `operator<<` / `operator>>` | `core/traversalops.h:136` / `:146` | lo mismo con streams |
| `container_stream::read` / `insert_nodes` | `core/container_stream.h` (~líneas 112-130) | primero lee en un buffer y después reemplaza |
| `BTree::push_back` | `trees/BTree.h:125` | lo único que aporta `BTree`: así el lector puede insertar |
| `TestBTreePersistence`, `RoundTrip` | `demos/DemoBTree.cpp:75`, `:16` | las pruebas |

**Cómo funciona:**

- `BTree` **no implementa** la persistencia: la hereda de `FileOp`, `PrintableOp` y `ReadableOp` a través de `FullTraversalOps`.
- **Escribir:** recorre en inorden y escribe cada nodo.
- **Leer de forma segura:**
  1. lee todos los nodos en un `Array` temporal,
  2. si algo falla, se detiene y el árbol queda igual que antes,
  3. si todo está bien, crea un árbol temporal con `push_back` y lo asigna con `destination = std::move(temp)`.

**Pruebas:**

- `RoundTrip` guarda, carga y compara los pares ordenados con `Dump`.
- Casos que cubre: árbol vacío, 1 elemento, duplicados, valores extremos, órdenes 3, 4 y 7, comparador descendente, después de borrar la mitad, idempotencia (guardar, leer y guardar da lo mismo), 9 textos inválidos (`TestInvalidRead`) y cadenas con espacios y comas.

---

## 8. FirstThat heredado

**Qué es:** `tree.FirstThat(pred)` devuelve el primer elemento que cumple `pred`. "Heredado" significa que `BTree` **no lo escribe**: lo recibe de un mixin.

**Piezas:**

| Pieza | Dónde | Qué hace |
|---|---|---|
| `class BTree : public Ops` con `Ops = FullTraversalOps` | `trees/BTree.h:24-26` | la herencia |
| `using FullTraversalOps = TraversalOps<CallOp, RCallOp, FirstThatOp, RFirstThatOp, ApplyFunctionOp, ...>` | `core/traversalops.h:289` | el paquete de mixins |
| `class FirstThatOp` → `FirstThat(this Self& c, pred, args...)` | `core/traversalops.h:73-80` | el método |
| `class RFirstThatOp` → `RFirstThat` | `core/traversalops.h:87-95` | lo mismo, de atrás hacia adelante |
| `traversal_detail::first_that` | `core/traversal_algorithms.h:22` | el algoritmo: recorre y para en el primero que cumple |
| prueba dentro de `TestTraversal` | `demos/utils/generic_tests.h:25`, uso en `:40` | la prueba |

**Cómo funciona:**

- `FirstThat` usa *deducing this* (`this Self& c`): dentro del mixin, `c` es el `BTree` real.
- Llama a `LockedTraversal::run<false>(c, first_that, pred)`, que toma el mutex y ejecuta `first_that(c.begin(), c.end(), pred)`.
- Funciona con **cualquier** contenedor que tenga `begin()` y `end()`. Lo único que aporta `BTree` es su iterador.

---

## 9. ApplyFunction heredado

**Qué es:** `tree.ApplyFunction(f, args...)` aplica `f` a cada elemento, y `f` puede **modificarlo**.

**Piezas:**

| Pieza | Dónde | Qué hace |
|---|---|---|
| `class ApplyFunctionOp` → `ApplyFunction(this Self& c, func, args...)` | `core/traversalops.h:125-129` | el método |
| `traversal_detail::for_each` | `core/traversal_algorithms.h:14` | aplica `func(nodo, args...)` a cada nodo |
| `begin(this Self& self)` | `trees/BTree.h:186` | da un iterador **modificable** si el árbol no es `const` |
| `TestApplyFunction` | `demos/utils/generic_tests.h:238` | prueba con `AddOne` y `AddX(10)` |

**Cómo funciona:**

- Toma el mutex y recorre de `begin()` a `end()` aplicando la función.
- Puede modificar porque `begin()` devuelve `BTreeIterator<Page>` (sin `const`) cuando el árbol no es `const`. Eso lo decide `IteratorFor<Self, ...>` (`trees/BTree.h:58`).
- **Condición:** la función **no debe cambiar el orden relativo** de las claves (lo dice el comentario de `begin`). Sumar 1 a todas mantiene el orden, así que es válido.

---

## 10. Iterator sin estructuras adicionales

**Qué es:** el iterador recorre el árbol **sin pila ni vector auxiliar**. Solo guarda dónde está.

**Piezas, todas en `trees/BTreePage.h`:**

| Pieza | Línea | Qué hace |
|---|---|---|
| `struct BTreePosition { page, index }` | `454` | todo el estado del iterador |
| `m_parent` + `parent()` | `95`, `369` | lo que permite subir sin pila |
| `position(page, reverse)` | `371` | por qué hijo se llegó, para saber qué clave sigue |
| `key(i, reverse)` / `child(i, reverse)` | `361` / `365` | acceso normal o en espejo |
| `BTreeTraversalBase`: `start`, `deepest`, `next_key`, `climb` | `465`, `467`, `472`, `479`, `487` | los pasos básicos |
| Política `InOrder`: `first` / `next` | `505`, `508`, `512` | el recorrido inorden |
| Políticas `PreOrder` / `PostOrder` | `523` / `539` | los otros recorridos |
| `class BTreeIterator` | `567` | el iterador |
| `go(pos)` | `572` | guarda la posición y apunta `m_ptr` a la clave |
| `BTreeIterator(Page* root)` / `explicit BTreeIterator(BTreePosition)` | `579` / `582` | arrancar desde el inicio / desde una posición |
| `operator++` | `585` | `go(Policy::next(m_pos))` |

**Cómo avanza en inorden (`next`):**

1. **Si hay un hijo a la derecha de la clave actual**, baja por él hasta la hoja más a la izquierda (`deepest`).
2. **Si no, y quedan claves en la página**, pasa a la siguiente (`next_key`).
3. **Si tampoco**, sube por los `m_parent` (`climb`) hasta un padre que tenga una clave justo a la derecha del hijo por el que llegó.
4. **Si llega a la raíz sin encontrarla**, termina: `page = nullptr`, que equivale a `end()`.

Ejemplo:

```
              [30 | 60]
            /     |     \
       [10 20] [40 50] [70 80]
```

| Estás en | Regla | Vas a |
|---|---|---|
| inicio | `first`: baja por la subpágina 0 | **10** |
| 10 (hoja) | 1: no hay hijo · 2: hay otra clave | **20** |
| 20 (hoja) | 2: no quedan claves · 3: sube; llegaste por la subpágina 0 y el padre tiene la clave 0 | **30** |
| 30 (interna) | 1: tiene hijo derecho → `deepest([40 50])` | **40** |
| 50 | 3: sube por la subpágina 1 → clave 1 del padre | **60** |
| 80 | 3: sube por la subpágina 2, pero el padre no tiene clave 2; llega a la raíz y no hay más | **fin** |

**Otros detalles:**

- **Inverso:** es el **mismo código**. Con `Reverse = true`, `key()`, `child()` y `position()` cuentan desde la derecha, así que `rbegin()` recorre de mayor a menor sin un algoritmo aparte.
- **`*it`, `it->` y `==`** vienen de `GeneralIterator` (`core/GeneralIterator.h`) y usan `m_ptr`.
- **En `BTree`:** `begin`, `end`, `rbegin` y `rend` están en `trees/BTree.h:186-192`; `lower_bound` y `upper_bound` en `:198` y `:202`, y usan `seek()` (`trees/BTreePage.h:433`) para arrancar en mitad del árbol.

---

## 11. Demos BTree (reaprovechar funcs)

**Qué es:** el demo de BTree **reutiliza** las pruebas genéricas que ya usan Vector, AVL, Hash y los demás, y solo añade lo que es propio del B\*.

**Lo reutilizado (`demos/utils/generic_tests.h`):**

| Función | Línea | Qué prueba |
|---|---|---|
| `Demo<C, Desc>(name)` | `365` → `344` | el director: ejecuta todo lo que el tipo admite |
| `TestStructure` | `177` / `206` | inserción, recorridos, impresión, copia, archivos |
| `TestTraversal` | `25` | `call`, `rcall`, iteradores y `FirstThat` |
| `TestApplyFunction` | `238` | `ApplyFunction` |
| `TestDescending` | `248` | con `std::greater` |
| `TestTree` | `327` | altura, recorridos y borrado de árbol |
| `DemoRaceCondition` | `212` | inserciones concurrentes |
| `TestInvalidRead` | `104` | lectura de texto inválido |
| `CheckTree` | `263` | invariantes del árbol |

**Cómo decide qué ejecutar:** `Demo` usa `if constexpr` con concepts (`Mutable`, `Insertable`, `TreeLike`, `Circular`). Si `BTree` cumple el concept, ejecuta la prueba; si no, la omite **en compilación**.

**Lo propio del B\* (`demos/DemoBTree.cpp`):**

| Función | Línea | Qué prueba |
|---|---|---|
| `Demo<BTreeOf<TX>, BTreeOf<TX, std::greater<TX>>>("BTree")` | `199` | llama a todas las genéricas |
| caracteres (dentro de `DemoBTree`) | `198`+ | 62 inserciones, búsquedas y borrados con `CheckTree` después de cada uno |
| `TestRange` | `38` | `lower_bound`/`upper_bound`/`range` frente a `std::lower_bound` |
| `TestBTreePersistence` + `RoundTrip` + `Dump` | `75`, `16`, `8` | persistencia |
| `TestBTreeRace` | `148` | concurrencia mixta |
| `static_assert`s | `34-36` | move `noexcept`, `find`/`range` y el concept de la página |

---

## 12. Pasarlo a un B\*

**Qué es:** un B\* mantiene las páginas **llenas al menos en 2/3** (el B clásico, en 1/2). Para lograrlo, antes de dividir **presta claves a una hermana**, y cuando divide reparte **2 páginas en 3**.

**Todo está en `trees/BTreePage.h`:**

| Pieza | Línea | B clásico | B\* |
|---|---|---|---|
| `split_sources = 2`, `split_targets = 3` | `63`, `65` | 1 → 2 | **2 → 3** |
| `fill_numerator/denominator = 2/3` + `min_keys()` | `67`, `145` | mínimo 1/2 | **mínimo 2/3** |
| `root_capacity(order) = 2·order + 1` | `79` | igual que las demás | **raíz más grande** |
| `is_root()` | `144` | — | la raíz se reconoce por tener otra capacidad |
| `insert` | `384` | divide de inmediato | **`redistribute1`, y si no puede, `split_child`** |
| `redistribute1` | `265` | — | presta a la hermana con más huecos (o pide a la que tenga más claves) |
| `redistribute_l2r` / `redistribute_r2l` | `249` / `235` | — | mueve claves entre hermanas **a través del padre** |
| `split_child` | `224` | — | junta 2 páginas llenas y las reparte en 3 |
| `Run`, `move_page`, `gather`, `split`, `fill`, `place` | `83`, `162`, `171`, `195`, `181`, `211` | — | aplanar N páginas en una tira y cortarla en M |
| `split_root` | `441` | raíz 1 → 2 | **raíz → 3 hijos** |
| `remove` | `402` | presta de 1 hermana o junta 2 → 1 | **`treat_underflow` y si no, `merge` 3 → 2** |
| `treat_underflow` = `redistribute1 ‖ redistribute2` | `299`, `282` | — | prueba con una hermana y luego con **dos** |
| `merge` | `302` | — | junta 3 páginas en 2 |
| `merge_root` | `317` | — | la raíz absorbe a sus 3 hijos y el árbol pierde un nivel |

**Ejemplo de `split_child` con orden 3:**

```
[a b c] + separador x + [d e f g]  →  gather  →  a b c x d e f g  (8 claves)
                                    →  split   →  [a b] c [x d] e [f g]
                                                         ↑       ↑ suben al padre
```

Cada página queda con 2 claves, el mínimo de 2/3. Un B clásico la habría dejado al 33%.

`BTree.h` solo toca la parte B\* en dos puntos: el constructor crea la raíz con `root_capacity` (`trees/BTree.h:71` y `:79`), y `internal_insert` llama a `split_root()` cuando la raíz se desborda (`trees/BTree.h:49`).

---

## 13. Documentación con Doxygen

**Qué es:** se generan páginas HTML a partir de los comentarios `/** ... */` del código.

**Piezas:**

| Pieza | Dónde | Qué hace |
|---|---|---|
| `Doxyfile` | raíz del proyecto | la configuración |
| `INPUT = docs/mainpage.md types.h Demos.h Demos.cpp demos main.cpp containers` | `Doxyfile` | qué archivos lee |
| `USE_MDFILE_AS_MAINPAGE = docs/mainpage.md` | `Doxyfile` | la portada |
| `HAVE_DOT`, `TEMPLATE_RELATIONS`, `INTERACTIVE_SVG` | `Doxyfile` | diagramas de clases y de herencia |
| `OUTPUT_LANGUAGE = Spanish` | `Doxyfile` | interfaz en español |
| `make doxygen` | `Makefile` | genera la documentación |
| `build/doxygen/html/index.html` | salida | lo que se abre en el navegador |

**Etiquetas que usa el código:**

| Etiqueta | Para qué | Ejemplo |
|---|---|---|
| `/** texto */` | descripción del método | todos los métodos |
| `@tparam` | parámetros de plantilla | `trees/BTree.h:21-22` |
| `@p nombre` | nombrar un parámetro dentro del texto | "Copia en profundidad @p other" |
| `@return` | qué devuelve | `try_insert` (`trees/BTree.h:119`) |
| `@throws` | qué excepción lanza | `root_capacity` (`trees/BTree.h:71`) |
| `@file` | descripción del archivo | `demos/DemoBTree.cpp:1` |
