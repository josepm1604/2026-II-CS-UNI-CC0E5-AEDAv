# `BTree` (árbol B*): implementación real
Este documento explica **el código que existe** en `containers/trees/BTree.h` y `containers/trees/BTreePage.h`. Complementa a `09_btree.md`, que es el diseño teórico (B-Tree clásico y 2-3 Tree). Aquí:

- qué variante del B-Tree implementa el proyecto (el B*, que sigue siendo un B-Tree pero con otras reglas de llenado y división),
- los tipos y traits,
- la lógica de insertar, borrar y buscar,
- los iteradores y recorridos,
- la visualización y la concurrencia,
- ejemplos paso a paso.

Archivos involucrados:

| Archivo | Contenido |
|---|---|
| `containers/trees/BTree.h` | `BTree`: la fachada pública (mutex, tamaño, API) |
| `containers/trees/BTreePage.h` | `BTreePage` (la lógica), `BTreeStatus`, `BTreePosition`, políticas de recorrido, `BTreeIterator` |
| `containers/core/traits.h` | `BTreeTraits`: configura todos los tipos |
| `containers/aliases.h` | `BTreeOf<T, Compare, Order>`: alias de uso cotidiano |
| `containers/core/GeneralNode.h` | `GeneralNode<T, R>`: par (valor, referencia) que se guarda |
| `containers/core/GeneralIterator.h` | base CRTP de los iteradores (`GeneralIterator<Derived, T>`) |
| `containers/core/traversalops.h` | mixins `FullTraversalOps` (`call`, `ApplyFunction`, `print_tree`...) |
| `containers/core/container_stream.h` | formato `[(valor,ref),...]` de `operator<<` / `operator>>` |
| `containers/lists/array.h` | `Array`: arreglo en el que cada página guarda claves y subpáginas |
| `containers/trees/binarytreeiterator.h` | `TreeOrderOps` (`InOrder()`, `PreOrder()`...) y `TreeTraversal` |

---

## 0. Requisitos pedidos y dónde está cada uno

Esta sección recorre **uno por uno** los puntos pedidos para el `BTree`. Para cada uno: qué se pedía, cómo se resolvió, y el código real con su archivo y línea.

| # | Requisito | Dónde está | Sección |
|---|---|---|---|
| 1 | Constructor copia | `BTree.h:85`, `BTreePage.h:323` | [0.1](#01-constructor-copia) |
| 2 | Move constructor | `BTree.h:93`, `BTree.h:96`, `BTree.h:102` | [0.2](#02-move-constructor-y-asignación) |
| 3 | Destructor seguro | `BTreePage.h:55`, `BTreePage.h:333` (no hay destructor escrito) | [0.3](#03-destructor-seguro-raii) |
| 4 | Traits | `traits.h:302`, `traits.h:66`, `BTreePage.h:19` | [0.4](#04-traits-y-conceptos) |
| 5 | `typedef` → `using` | todos los archivos del árbol | [0.5](#05-typedef--using) |
| 6 | Concurrencia | `traversalops.h:37`, `BTree.h:110-218` | [0.6](#06-concurrencia) |
| 7 | Persistencia | `traversalops.h:136-279`, `container_stream.h:64-130`, `BTree.h:125` | [0.7](#07-persistencia) |
| 8 | `FirstThat` heredado | `traversalops.h:73`, `BTree.h:26` | [0.8](#08-firstthat-y-applyfunction-heredados) |
| 9 | `ApplyFunction` heredado | `traversalops.h:125`, `BTree.h:186` | [0.8](#08-firstthat-y-applyfunction-heredados) |
| 10 | Iterador sin estructuras adicionales | `BTreePage.h:442-582` | [0.9](#09-iterador-sin-estructuras-adicionales) |
| 11 | Demos BTree (reaprovechar funciones) | `demos/utils/generic_tests.h:344`, `demos/DemoBTree.cpp:198` | [0.10](#010-demos-del-btree-reaprovechando-funciones) |
| 12 | Pasarlo a un B* | `BTreePage.h:62-72`, `split`, `redistribute*`, `merge` | [0.11](#011-b-una-variante-del-b-tree) |
| 13 | Documentación con Doxygen | `Doxyfile`, comentarios `/** */` | [0.12](#012-documentación-con-doxygen) |

### 0.1 Constructor copia

**Qué se pide**: copiar un árbol crea otro **independiente** (copia en profundidad): modificar la copia no toca al original.

**Cómo está hecho**: en dos niveles.

1. **`BTreePage`** copia sus claves y luego, recursivamente, cada subpágina con `std::make_unique<BTreePage>(*other.m_pages[i])`. A cada hija copiada le pone como padre la página nueva (`adopt`), porque si no apuntaría al padre del árbol original.

```cpp
// containers/trees/BTreePage.h:323
BTreePage(const BTreePage& other)
    : m_keys(other.m_keys), m_pages(other.m_pages.size()), m_count(other.m_count),
      m_maxKeys(other.m_maxKeys), m_maxKeysForChilds(other.m_maxKeysForChilds) {
    for (Index i = 0; i <= m_count; ++i)
        if (other.m_pages[i]) adopt((m_pages[i] = std::make_unique<BTreePage>(*other.m_pages[i])).get());
}

BTreePage& operator=(const BTreePage&) = delete;   // :330, solo se copia construyendo
```

2. **`BTree`** bloquea el mutex del **origen** (para que nadie lo modifique mientras se copia), copia la raíz en una página temporal y la intercambia con la suya:

```cpp
// containers/trees/BTree.h:85
BTree(const BTree& other) : BTree(other.order()) {
    std::lock_guard lock(other.m_mutex);
    Page copy(other.m_root);
    m_root.swap(copy);
    m_size = other.m_size;
}
```

Puntos finos:

- `: BTree(other.order())` delega en el constructor normal, así la copia tiene **el mismo orden** que el original aunque se haya creado con `BTree(5)` en tiempo de ejecución.
- **Seguro ante excepciones sin rollback manual**: si un `make_unique` lanza a mitad de la copia, los `unique_ptr` ya creados dentro de `m_pages` se liberan solos al destruirse la página a medio construir. El árbol destino no se tocó, porque el `swap` es lo último.
- El mutex **no se copia** (`LockableOp(const LockableOp&)` no hace nada, `traversalops.h:47`): cada árbol tiene el suyo.
- Se prueba en `TestCopyAndClear` (demo genérica) y en `TestBTreePersistence`, que comprueba que el árbol leído no comparte estado: `afterRemove.insert(100000, 1); if (o3.contains(100000)) throw ...` (`demos/DemoBTree.cpp:118`).

### 0.2 Move constructor y asignación

**Qué se pide**: mover un árbol es barato (no copia páginas) y deja al origen vacío pero válido.

```cpp
// containers/trees/BTree.h:93
BTree(BTree&& other) noexcept : BTree(other.order()) { swap(other); }

// :96 — una sola asignación sirve para copiar y para mover (copy-and-swap)
BTree& operator=(BTree other) noexcept {
    swap(other);
    return *this;
}

// :102
void swap(BTree& other) noexcept {
    if (this == &other) return;
    std::scoped_lock lock(this->m_mutex, other.m_mutex);
    m_root.swap(other.m_root);
    std::swap(m_size, other.m_size);
}
```

Lógica:

- El move crea un árbol vacío **del mismo orden** y luego intercambia: `this` se queda con las páginas de `other`, y `other` con la raíz vacía. Por eso el origen queda vacío y usable.
- `operator=(BTree other)` recibe **por valor**: si se llama con un lvalue, `other` se construye por copia; si con un rvalue, por move. Luego un `swap` y el destructor de `other` libera lo viejo. Así no hay que escribir dos asignaciones ni preocuparse por la autoasignación.
- `swap` usa `std::scoped_lock` con **los dos** mutex a la vez: evita el interbloqueo si un hilo hace `a.swap(b)` y otro `b.swap(a)`.
- **`BTreePage::swap`** (`BTreePage.h:339`) intercambia los arreglos y luego llama `adopt_children()` en las dos páginas. Esto es necesario porque la raíz es un objeto dentro del árbol (no un puntero): las hijas tenían `m_parent` apuntando a la raíz vieja y hay que reapuntarlas.

```cpp
// containers/trees/BTreePage.h:339
void swap(BTreePage& other) noexcept {
    std::swap(m_keys, other.m_keys);
    std::swap(m_pages, other.m_pages);
    std::swap(m_count, other.m_count);
    std::swap(m_maxKeys, other.m_maxKeys);
    std::swap(m_maxKeysForChilds, other.m_maxKeysForChilds);
    adopt_children();
    other.adopt_children();
}
```

- `noexcept` se verifica en compilación: `static_assert(NothrowMovable<BTreeOf<TX>>, ...)` (`demos/DemoBTree.cpp:34`). Esto importa porque `std::vector<BTree>` solo mueve (en vez de copiar) si el move es `noexcept`.
- Ojo: el move constructor delega en `BTree(other.order())`, que reserva los arreglos de una raíz vacía. Si esa reserva fallara por falta de memoria, al ser `noexcept` el programa termina (`std::terminate`) en lugar de lanzar.

### 0.3 Destructor seguro (RAII)

**Qué se pide**: destruir el árbol libera todas las páginas, sin fugas y sin liberar dos veces.

**Cómo está hecho**: **no hay destructor escrito** (ni `~BTree` ni `~BTreePage`). Las subpáginas las posee un `std::unique_ptr`:

```cpp
// containers/trees/BTreePage.h:55-57
using OwnedPage = std::unique_ptr<BTreePage>;
using Keys  = typename Traits::template Storage<Node>;       // Array<Node>
using Pages = typename Traits::template Storage<OwnedPage>;  // Array<unique_ptr<BTreePage>>
```

Al destruirse una página se destruye su arreglo `m_pages`, que destruye cada `unique_ptr`, que destruye la subpágina, y así recursivamente hasta las hojas. Es la "regla del cero": el compilador genera el destructor correcto.

Por qué es seguro:

- **Un solo dueño por página**: el `unique_ptr` no se puede copiar, así que es imposible que dos páginas crean ser dueñas de la misma hija (eso causaría doble `delete`).
- **Mover deja `nullptr`**: cuando `gather`, `split`, `fill` o `redistribute_*` pasan una hija de una página a otra, lo hacen con `std::move`, y el origen queda en `nullptr`. Al destruirse no libera nada.
- Los punteros que se usan para navegar (`child()`, `sibling()`, `parent()`, `m_parent`) son **crudos y sin dueño**: nunca se liberan.
- La recursión de destrucción tiene profundidad = altura del árbol, que es `O(log n)`: no hay riesgo de desbordar la pila.

`clear()` usa lo mismo: `reset()` suelta los `unique_ptr` de la raíz.

```cpp
// containers/trees/BTreePage.h:333
void reset() {
    for (OwnedPage& page : m_pages)
        page.reset();
    m_count = 0;
}
```

### 0.4 Traits y conceptos

**Qué se pide**: que los tipos del árbol (clave, referencia, comparador, orden, iteradores) se configuren desde un trait, no estén fijos en la clase.

```cpp
// containers/core/traits.h:302
template <typename T, typename Comparator = std::less<T>, Count Order = 3, typename R = Ref>
    requires ComparatorFor<Comparator, T> && (Order >= 3)
struct BTreeTraits {
    using value_type = T;
    using ref_type = R;
    using Compare = Comparator;
    using Node = GeneralNode<T, R>;
    using Index = Offset;                                          // std::ptrdiff_t, con signo
    template <typename E> using Storage = Array<ArrayTraits<E>>;   // dónde guarda la página
    using Page = BTreePage<BTreeTraits>;
    template <typename P, TreeOrder O = TreeOrder::InOrder, Bool Reverse = false>
    using Iterator = BTreeIterator<P, O, Reverse>;
    using ForwardIterator = Iterator<Page>;
    using BackwardIterator = Iterator<Page, TreeOrder::InOrder, true>;
    using ConstForwardIterator = Iterator<const Page>;
    using ConstBackwardIterator = Iterator<const Page, TreeOrder::InOrder, true>;
    static constexpr Index order = Order;
};
```

- `BTree` y `BTreePage` **no nombran ningún tipo concreto**: todo sale de `Traits::...`. Cambiar el arreglo de almacenamiento (`Storage`), el comparador o el tipo de referencia es cambiar el trait.
- `Storage` es una **plantilla de alias** (`template <typename E> using`), porque la página necesita dos arreglos de tipos distintos: uno de `Node` y otro de `unique_ptr<BTreePage>`.
- El trait se valida con **conceptos** (C++20), así un trait mal escrito da un error claro en vez de uno enorme de plantillas:

```cpp
// containers/core/traits.h:66
template <typename Traits>
concept BTreeTraitsConcept = BidirectionalContainerTraits<Traits> && OrderedTraits<Traits> && requires {
    typename Traits::ref_type;
    typename Traits::Index;
    typename Traits::Page;
    requires Traits::order >= 3;
};

// containers/trees/BTree.h:24
template <typename Traits, typename Ops = FullTraversalOps>
    requires BTreeTraitsConcept<Traits> && BTreePageConcept<typename Traits::Page>
class BTree : public Ops, public TreeOrderOps { ... };
```

- `BTreePageConcept` (`BTreePage.h:19`) describe lo que `BTree` necesita de una página (`insert`, `remove`, `search`, `seek`, `split_root`, `reset`, `swap`, copia...). Se podría poner otra página que lo cumpla.
- Además, `OptionalLookup` y `RangeQueryable` (`traits.h:75`, `traits.h:82`) describen la interfaz pública, y `demos/DemoBTree.cpp:34-36` comprueba con `static_assert` que el árbol y la página los cumplen.
- Alias de uso diario: `BTreeOf<T, Compare, Order>` en `containers/aliases.h`.

### 0.5 `typedef` → `using`

**Qué se pide**: reemplazar los `typedef` por declaraciones `using`.

**Estado**: en `BTree.h`, `BTreePage.h`, `traits.h` y `array.h` **no queda ningún `typedef`** (se puede comprobar con `grep -n typedef` sobre esos archivos). Todo es `using`:

```cpp
// antes (estilo viejo)
typedef typename Traits::value_type value_type;
typedef BTreePage* PagePtr;

// ahora (BTreePage.h:48-60)
using value_type = typename Traits::value_type;
using PagePtr = BTreePage*;
template <typename Self>
using PtrFor = std::conditional_t<std::is_const_v<Self>, ConstPagePtr, PagePtr>;
```

Por qué `using`:

- Se lee de izquierda a derecha (`nombre = tipo`), como una asignación.
- **Puede ser plantilla**, `typedef` no. El árbol lo necesita en varios sitios: `Storage<E>`, `Iterator<P, O, Reverse>`, `PtrFor<Self>`, `IteratorFor<Self, Reverse>` (`BTree.h:58`), `Traversal<Order, Reverse>` (`BTree.h:41`), `BTreeKeyOf<Page>` (`BTreePage.h:550`).

### 0.6 Concurrencia

**Qué se pide**: que varios hilos puedan usar el mismo árbol sin perder datos ni romper su estructura.

**El mutex** viene heredado del mixin `LockableOp`, que está en la base de `FullTraversalOps`:

```cpp
// containers/core/traversalops.h:37
class LockableOp {
protected:
    mutable std::recursive_mutex m_mutex;     // mutable: los métodos const también bloquean
public:
    LockableOp() = default;
    LockableOp(const LockableOp&) noexcept {}                         // no se copia el mutex
    LockableOp& operator=(const LockableOp&) noexcept { return *this; }
};

// :282
template <class... Ops>
class TraversalOps : public LockableOp, public Ops... {};
```

**En `BTree`**, toda operación pública que lee o escribe toma el mutex con RAII (`std::lock_guard`), y llama a una versión interna que no bloquea:

```cpp
// containers/trees/BTree.h:110
void insert(const value_type& value, const ref_type& ref) {
    std::lock_guard lock(this->m_mutex);
    internal_insert(value, ref, false);
}
// igual en try_insert (:119), remove (:131), find (:139), find_ref (:146), contains (:153),
// clear (:159), size (:166), height (:174) y range (:211)
```

Decisiones de diseño:

| Decisión | Por qué |
|---|---|
| `std::recursive_mutex` | `empty()` llama a `size()`, y `call`/`ApplyFunction` llaman a funciones del usuario con el mutex tomado; si esa función vuelve a usar el árbol (`tree.size()`), un mutex normal se bloquearía contra sí mismo |
| `find`/`find_ref` devuelven `std::optional` con **copia** | un puntero al interior quedaría colgando si otro hilo mueve claves o libera páginas justo después |
| `swap` con `std::scoped_lock(a, b)` | toma los dos mutex sin riesgo de interbloqueo |
| constructor copia bloquea al origen | nadie lo modifica a mitad de la copia |
| `range` bloquea durante todo el recorrido | es la forma segura de recorrer un rango con otros hilos escribiendo |
| `begin()`, `lower_bound()`, etc. **no** bloquean | un iterador devuelto no se puede proteger; para recorrer de forma segura se usa `call` o `range` |

Los mixins de recorrido bloquean así (`traversalops.h:62`):

```cpp
template <Bool Reverse, class Self, class Algorithm, class... Args>
static decltype(auto) run(Self& c, Algorithm algorithm, Args&&... args) {
    std::lock_guard lock(c.m_mutex);
    if constexpr (Reverse) return algorithm(c.rbegin(), c.rend(), std::forward<Args>(args)...);
    else                   return algorithm(c.begin(), c.end(), std::forward<Args>(args)...);
}
```

**Pruebas** (`demos/DemoBTree.cpp:148`, `TestBTreeRace`):

1. 5 hilos hacen `try_insert` de las **mismas** 20000 claves → exactamente un ganador por clave (contador `std::atomic`).
2. Escritores hacen `insert`/`remove` mientras 2 lectores recorren con `call` comprobando que el orden nunca se rompe → estado final exacto.

Y `DemoRaceCondition<BTreeOf<TX>>` (200000 elementos con `push_back` desde 5 hilos, `demos/utils/generic_tests.h:212`), que corre dentro de `Demo`.

### 0.7 Persistencia

**Qué se pide**: guardar el árbol en un archivo/stream y volver a leerlo igual.

**Cómo está hecho**: `BTree` **no escribe nada propio**; hereda `PrintableOp`, `ReadableOp` y `FileOp` de `FullTraversalOps`. Lo único que el árbol aporta es `push_back`, que es lo que usa la lectura para insertar:

```cpp
// containers/trees/BTree.h:125
void push_back(const value_type& value, const ref_type& ref) { insert(value, ref); }
```

**Escritura** (`container_stream.h:66`): recorre en orden con `call` (toma el mutex) y escribe `[(valor,ref),(valor,ref),...]`.

```cpp
template <PrintableContainer Container>
std::ostream& write(std::ostream& os, const Container& container) {
    os << StreamDelimiters::container_open;
    Bool first = true;
    container.call([&](const auto& node) {
        if (!first) os << StreamDelimiters::separator;
        first = false;
        os << node;
    });
    return os << StreamDelimiters::container_close;
}
```

**Lectura** (`container_stream.h:112-128`): lee primero **todos** los nodos a un `std::vector`; si el formato es inválido se detiene con el stream en fallo y **el árbol no cambia**. Si todo salió bien, construye un árbol temporal y lo asigna con move:

```cpp
template <ReadableContainer Container>
void insert_nodes(Container& destination, const std::vector<GeneralNode<...>>& nodes) {
    Container temp;
    for (const auto& node : nodes)
        temp.push_back(node.getValue(), node.getRef());
    destination = std::move(temp);     // usa el operator= copy-and-swap de 0.2
}
```

Así la lectura tiene **garantía fuerte**: o se lee todo, o el árbol queda como estaba.

**Archivos** (`FileOp`, `traversalops.h:203`): `save(path)`/`load(path)` usan el mismo formato; `save_records`/`load_records` usan una línea `id valor` por elemento (ignora líneas vacías y comentarios `#`). Todos lanzan `std::runtime_error` si el archivo no abre o el formato es inválido.

```cpp
t.save("arbol.txt");   t.load("arbol.txt");
t.save_records("arbol.rec");  t.load_records("arbol.rec");
std::cout << t;        std::cin >> t;
```

**Pruebas** (`TestBTreePersistence`, `demos/DemoBTree.cpp:75`, con los ayudantes `RoundTrip` de `demos/DemoBTree.cpp:16` y `TestInvalidRead` de `demos/utils/generic_tests.h:104`): vacío, un elemento, duplicados, extremos de `int`, 5000 claves en órdenes 3/4/7, comparador `std::greater`, después de borrar la mitad, que guardar-leer-guardar dé el mismo texto, 9 textos inválidos que deben fallar sin tocar el árbol, y cadenas con espacios, comas y paréntesis.

Limitación: la lectura crea `Container temp` con el **orden por defecto del trait**. Un árbol creado con `BTree(5)` en tiempo de ejecución, al leerse, vuelve al orden del trait (el contenido es el mismo, solo cambia la forma de las páginas).

### 0.8 `FirstThat` y `ApplyFunction` heredados

**Qué se pide**: que `FirstThat`, `ApplyFunction` (y `call`, `rcall`, `RFirstThat`) no se reescriban en cada estructura, sino que se **hereden**.

**Cómo está hecho**: son mixins. `BTree` hereda de `Ops = FullTraversalOps` (`BTree.h:26`), que combina:

```cpp
// containers/core/traversalops.h:289
using FullTraversalOps = TraversalOps<CallOp, RCallOp, FirstThatOp, RFirstThatOp,
                                      ApplyFunctionOp, PrintableOp, ReadableOp, VisualOp, FileOp>;
```

Cada mixin usa ***deducing this*** (C++23, `this Self& c`): dentro del mixin, `c` es **el árbol concreto** (no la base), así que puede llamar a `c.begin()`/`c.end()` del `BTree` sin `virtual` y sin CRTP:

```cpp
// containers/core/traversalops.h:73
class FirstThatOp {
public:
    template <class Self, class Pred, class... Args>
    decltype(auto) FirstThat(this Self& c, Pred&& pred, Args&&... args) {
        return LockedTraversal::run<false>(c, traversal_detail::first_that,
                                           std::forward<Pred>(pred), std::forward<Args>(args)...);
    }
};

// :125
class ApplyFunctionOp {
public:
    template <class Self, class Func, class... Args>
    void ApplyFunction(this Self& c, Func&& func, Args&&... args) {
        LockedTraversal::run<false>(c, traversal_detail::for_each,
                                    std::forward<Func>(func), std::forward<Args>(args)...);
    }
};
```

Lo único que el árbol debe dar es `begin()/end()/rbegin()/rend()`:

```cpp
// containers/trees/BTree.h:186
template <typename Self> auto begin(this Self& self) { return IteratorFor<Self, false>(&self.m_root); }
template <typename Self> auto end(this Self&)        { return IteratorFor<Self, false>(); }
template <typename Self> auto rbegin(this Self& self){ return IteratorFor<Self, true>(&self.m_root); }
template <typename Self> auto rend(this Self&)       { return IteratorFor<Self, true>(); }
```

- Si el árbol es `const`, `IteratorFor` da un iterador sobre `const Page` y `ApplyFunction` no compila (no se puede modificar). Si no es `const`, el iterador permite modificar la clave.
- `FirstThat` lanza `std::runtime_error` si ningún elemento cumple el predicado.
- Los argumentos extra se reenvían a la función: `t.ApplyFunction(AddX<TX>, TX(10))` (`demos/utils/generic_tests.h:242`).
- **Cuidado**: `ApplyFunction` puede cambiar la clave; si cambia su orden relativo (por ejemplo, negar todas), el árbol queda inválido. Sumar una constante a todas sí conserva el orden.

Uso en la demo (`TestApplyFunction`, `demos/utils/generic_tests.h:238`), que corre también para el `BTree`:

```cpp
container.ApplyFunction(AddOne);
container.ApplyFunction(AddX<TX>, TX(10));
```

### 0.9 Iterador sin estructuras adicionales

**Qué se pide**: que el iterador recorra el árbol **sin pila, cola ni vector auxiliar**.

**La idea**: cada página guarda un puntero a su padre (`m_parent`, `BTreePage.h:88`). Con eso, el iterador solo necesita saber **dónde está ahora**: (página, índice). Para avanzar, baja por los hijos o sube por `m_parent`.

```cpp
// containers/trees/BTreePage.h:446 — TODO el estado del iterador
template <typename Page>
struct BTreePosition {
    Page* page = nullptr;      // nullptr = fin
    typename std::remove_const_t<Page>::Index index = 0;
};

// :559
template <typename Page, TreeOrder Order, Bool Reverse>
class BTreeIterator : public GeneralIterator<BTreeIterator<Page, Order, Reverse>, BTreeKeyOf<Page>> {
    using Policy = BTreeTraversalPolicy<Order, Reverse>;
    BTreePosition<Page> m_pos;                // ← único dato propio

    void go(BTreePosition<Page> pos) {
        m_pos = pos;
        this->m_ptr = pos.page ? &pos.page->key(pos.index, Reverse) : nullptr;
    }
public:
    BTreeIterator(Page* root = nullptr) : Parent(nullptr) { go(Policy::first(root)); }
    explicit BTreeIterator(BTreePosition<Page> pos) : Parent(nullptr) { go(pos); }
    BTreeIterator& operator++() { go(Policy::next(m_pos)); return *this; }
};
```

**Avanzar en inorden** (`BTreePage.h:505`), en tres casos:

```cpp
template <typename Page> static BTreePosition<Page> next(BTreePosition<Page> pos) {
    // 1. hay subpágina a la derecha de la clave actual → bajar a su hoja más a la izquierda
    if (Page* right = pos.page->child(pos.index + 1, Reverse)) return {Base::deepest(right), 0};
    // 2. queda otra clave en esta misma página → esa
    if (auto same = Base::next_key(pos); same.page) return same;
    // 3. página terminada → subir por parent() hasta un ancestro con claves pendientes
    return Base::climb(pos.page, [](Page* parent, auto i) {
        return i < parent->size() ? BTreePosition<Page>{parent, i} : BTreePosition<Page>{};
    });
}
```

`climb` (`BTreePage.h:480`) sube con `page->parent()` y pregunta al padre en qué posición está la hija (`position`, que la busca entre sus `orden + 1` subpáginas). No guarda el camino.

**Ventajas**:

- Copiar un iterador es copiar 3 valores (puntero actual, página, índice). No hay asignaciones de memoria al iterar.
- Costo total de recorrer todo: `O(n)` (cada página se baja y se sube una vez); memoria extra `O(1)`.
- El **inverso** no es otro algoritmo: `Reverse = true` hace que `key(i, true)` y `child(i, true)` cuenten desde la derecha (ver 5.4). Un solo código sirve para los 6 recorridos.
- `GeneralIterator` (`GeneralIterator.h:14`) es una base **CRTP** que aporta `*`, `->` y `==`; `operator==` recibe el tipo derivado, así que no se pueden comparar iteradores de tipos distintos.

**El precio**: hay que mantener `m_parent` correcto. Por eso toda operación que mueve una subpágina llama a `adopt`/`adopt_children` (`fill`, `place`, `redistribute_*`, `swap`, copia).

### 0.10 Demos del BTree reaprovechando funciones

Las demos están separadas por estructura en `demos/`, y `Demos.cpp` solo las junta con `#include` (unity build). Así `make` y `./main btree` funcionan igual que antes:

```
demos/
├── utils/
│   ├── common.h          includes comunes
│   ├── concepts.h        Insertable, TreeLike, Mutable, Circular, Copyable...
│   ├── helpers.h         PrintColor, WithDemoFile, SaveTo, LoadFrom, RunThreads, Check, Expect, Sorted...
│   ├── generic_tests.h   TestContainer, TestTraversal, TestRaceCondition, CheckTree, TestTree..., Demo<C>()
│   └── avl_steps.h       Unbalanced y AVLStep (AVL y hash paso a paso)
├── DemoBTree.cpp         ← lo del B*: DemoBTree, TestRange, TestBTreePersistence, TestBTreeRace, RoundTrip, Dump
├── DemoLists.cpp  DemoHeap.cpp  DemoTrees.cpp  DemoHash.cpp
├── DemoMerkle.cpp  DemoSheet.cpp  DemoFiles.cpp
Demos.cpp                 #include "demos/DemoLists.cpp" ... #include "demos/DemoFiles.cpp"
```


**Qué se pide**: que la demo del `BTree` use las mismas funciones de prueba que el resto de estructuras, en vez de escribir pruebas nuevas desde cero.

**Cómo está hecho**: `DemoBTree` empieza llamando a la **demo genérica**, la misma que usan `Vector`, listas, AVL, etc.:

```cpp
// demos/DemoBTree.cpp:198
void DemoBTree() {
    Demo<BTreeOf<TX>, BTreeOf<TX, std::greater<TX>>>("BTree");
    ...
}
```

`Demo` (`demos/utils/generic_tests.h:344`) decide **qué pruebas corren según lo que el tipo soporta**, con conceptos e `if constexpr`:

```cpp
template <typename Desc = void, typename C> void Demo(C& container, const std::string& name) {
    PrintColor("Demo" + name);
    TestStructure(container, name);                           // insertar, recorrer, imprimir, persistir, copiar, hilos
    if constexpr (Circular<C>)                 PrintCycles(container, "");
    if constexpr (Mutable<C> && Insertable<C>) TestApplyFunction(container);
    if constexpr (!std::is_void_v<Desc>)       TestDescending<Desc>(name + " descendente");
    if constexpr (TreeLike<C>)                 TestTree<C>(name);   // dibujo, 6 recorridos, remove, altura
    if constexpr (Mutable<C> && Insertable<C>) DemoRaceCondition<C>(name);
}
```

Funciones genéricas que reutiliza el `BTree`: `TestStructure`, `TestContainer`, `TestTraversal`, `TestVisualize`, `TestGenericContainer`, `TestInvalidRead`, `TestCopyAndClear`, `TestRaceCondition`, `TestApplyFunction`, `TestDescending`, `TestTree`, `TestTreeTraversals`, `TestTreeRemove`, `TestTreeHeight`, `CheckTree`, `DemoRaceCondition`.

Después vienen solo las pruebas **propias del B\***. Todas se apoyan en ayudantes compartidos de `demos/utils/`, en vez de repetir código:

| Ayudante reutilizado | Dónde | Qué reemplazó en las pruebas del BTree |
|---|---|---|
| `WithDemoFile` + `SaveTo` + `LoadFrom` | `demos/utils/helpers.h:45-78` | `RoundTrip` ya no abre `ofstream`/`ifstream` a mano ni borra el archivo con `std::remove`; si algo lanza, el archivo igual se borra |
| `RoundTrip` | `demos/DemoBTree.cpp:16` | el bloque de `DemoBTree` que guardaba `btree.txt`, lo leía y comparaba tamaño y `find_ref` clave por clave: ahora es una línea, y compara todos los pares (valor, ref) y el orden |
| `TestInvalidRead(c, name, text)` | `demos/utils/generic_tests.h:104` | el bucle de 9 textos inválidos de `TestBTreePersistence`; se le agregó el parámetro `text` (con el mismo valor por defecto, así que los demás contenedores no cambian) |
| `RunThreads` | `demos/utils/helpers.h:149` | ahora también lo usa `TestRaceCondition` (genérica) en vez de su propio bucle de `std::thread` |
| `DemoRaceCondition<C>` | dentro de `Demo` | se quitó la llamada repetida al final de `DemoBTree`, y la primera parte de `TestBTreeRace` (5 hilos con claves disjuntas), porque `Demo` ya corre exactamente esa prueba con 200000 elementos |
| `CheckTree` | `demos/utils/generic_tests.h:263` | comprueba el orden del inorden y el tamaño después de **cada** inserción y borrado |

```cpp
// demos/DemoBTree.cpp:16
template <typename Tree> Tree RoundTrip(const Tree& tree, const std::string& label, const std::string& file) {
    Tree loaded;
    WithDemoFile(file, [&] {
        SaveTo(file, tree);
        LoadFrom(file, loaded);
    });
    // ... compara Dump(tree) con Dump(loaded) y que siga ordenado
    return loaded;
}

// demos/DemoBTree.cpp:198
void DemoBTree() {
    Demo<BTreeOf<TX>, BTreeOf<TX, std::greater<TX>>>("BTree");     // todas las pruebas genéricas
    ...
    BTreeOf<Char> tree;
    for (std::size_t i = 0; i < inserts.size(); ++i) {
        tree.try_insert(inserts[i], static_cast<Ref>(i * i));
        CheckTree(tree, std::string("BTree insert ") + inserts[i]);
    }
    ...
    RoundTrip(tree, "BTree caracteres (guardar y leer)", "btree.txt");
    ...
    TestRange<BTreeOf<TX, std::less<TX>, 4>>();
    TestBTreePersistence();   // usa RoundTrip y TestInvalidRead
    TestBTreeRace();          // usa RunThreads y CheckTree
}
```

Lo que queda propio del B\* en `DemoBTree`:

1. 62 caracteres con `try_insert` y `CheckTree` después de cada uno.
2. Rechazo de duplicado, dibujo en dos layouts, `find_ref` de todas las claves.
3. `RoundTrip` del árbol de caracteres.
4. Borrar todas en otro orden con `CheckTree` tras cada borrado; al final el árbol queda vacío.
5. `TestRange` (lower/upper_bound/range contra `std::lower_bound`), `TestBTreePersistence` (casos límite) y `TestBTreeRace` (`try_insert` disputado e insert/remove con lectores concurrentes).

Se ejecuta con `btree` en `main.cpp:37`.

### 0.11 B*: una variante del B-Tree

**Qué se pide**: pasar el B-Tree a su variante **B\***. Un B* **es un B-Tree**: mantiene todas sus invariantes (claves ordenadas, `n + 1` hijos por página, todas las hojas a la misma profundidad, búsqueda idéntica). Lo único que cambia es la política de llenado y de reorganización: páginas llenas al menos en **2/3** (en vez de 1/2) y, al desbordarse, dividir **2 páginas en 3** (en vez de 1 en 2).

**Las constantes que lo definen** (`BTreePage.h:62-72`):

```cpp
static constexpr Index split_sources = 2;                          // se juntan 2 páginas llenas...
static constexpr Index split_targets = 3;                          // ...y salen 3
static constexpr Index fill_numerator = 2, fill_denominator = 3;   // mínimo 2/3
static constexpr Index min_order = 3;
static constexpr Index root_capacity(Index order) { return split_sources * order + 1; }

Index min_keys() const { return fill_numerator * m_maxKeys / fill_denominator; }   // :138
```

**Qué cambia respecto al B-Tree clásico** (solo inserción y borrado; búsqueda y recorridos son iguales) y dónde:

| Situación | B-Tree clásico | B* del proyecto | Código |
|---|---|---|---|
| Hoja con una clave de más | dividir 1 → 2 | 1º **pasar claves a una hermana** con espacio | `redistribute1`, `redistribute_r2l/l2r` (`BTreePage.h:228-272`) |
| Hermanas llenas | — | **juntar 2 llenas y repartir en 3** | `split_child` + `split` (`:188`, `:217`) |
| Raíz desbordada | dividir 1 → 2 | dividir 1 → **3** (por eso le caben `2*orden+1`) | `split_root` (`:434`) |
| Hoja con menos del mínimo | rotar o juntar 2 → 1 | 1º pedir a **una** hermana, luego a **las dos** | `treat_underflow` = `redistribute1 \|\| redistribute2` (`:258-292`) |
| No alcanza | — | **juntar 3 en 2** | `merge` (`:295`) |
| Raíz con 2 claves y no alcanza | — | juntar las 3 hijas **dentro de la raíz** | `merge_root` (`:310`) |

El corazón del 2 → 3 es `split`, que reparte una secuencia aplanada (`Run`) en 3 páginas y deja 2 claves para el padre:

```cpp
// containers/trees/BTreePage.h:188
Run split(Run& run, Pages targets) const {
    Index total = run.keys.size();
    assert(total >= split_sources * (min_order + 1));
    Index share = (total - (split_targets - 1)) / split_targets;   // claves por página
    Run up;
    Index i = 0;
    for (Index k = 0; k < split_targets; ++k) {
        OwnedPage page = targets[k] ? std::move(targets[k]) : new_child();   // reusa las 2 viejas, crea 1
        i = page->fill(run, i, k + 1 < split_targets ? share : total - i);
        up.pages.push_back(std::move(page));
        if (k + 1 < split_targets) up.keys.push_back(run.keys[i++]);       // clave que sube al padre
    }
    return up;
}
```

Las mismas piezas (`gather`, `split`, `fill`, `place`) sirven para `split_child`, `split_root`, `merge` y `merge_root`: no hay lógica repetida. El detalle paso a paso con dibujos está en las secciones 3 y 4.

### 0.12 Documentación con Doxygen

**Qué se pide**: documentar el código para que Doxygen genere la referencia.

**Configuración** (`Doxyfile` en la raíz):

```
PROJECT_NAME           = "Estructuras de Datos"
OUTPUT_DIRECTORY       = build/doxygen
OUTPUT_LANGUAGE        = Spanish
INPUT                  = docs/mainpage.md types.h Demos.h Demos.cpp demos main.cpp containers
RECURSIVE              = YES
USE_MDFILE_AS_MAINPAGE = docs/mainpage.md
EXTRACT_ALL            = YES
GENERATE_LATEX         = NO
```

Se genera con `doxygen Doxyfile` y se abre `build/doxygen/html/index.html`.

**Estilo de los comentarios**: bloques `/** ... */` encima de cada clase, método y constante, con los comandos de Doxygen:

| Comando | Para qué | Ejemplo |
|---|---|---|
| `@tparam` | parámetro de plantilla | `@tparam Traits Tipos de valor, referencia, comparador...` (`BTree.h:21`) |
| `@p nombre` | nombrar un parámetro en el texto | `Copia en profundidad @p other.` (`BTree.h:84`) |
| `@return` | qué devuelve | `@return \`false\` si ya existía.` (`BTree.h:117`) |
| `@throws` | qué lanza | `@throws std::invalid_argument si el orden es menor...` (`BTree.h:70`) |

```cpp
// containers/trees/BTree.h:18
/**
 * Árbol B* en memoria: las páginas se mantienen llenas al menos en 2/3 y, al desbordarse, dos páginas se dividen en tres.
 * La raíz admite `2 * orden + 1` claves y el resto `orden`.
 * @tparam Traits Tipos de valor, referencia, comparador, página e iteradores, y el orden por defecto.
 * @tparam Ops Mixins de recorrido, impresión y lectura.
 */
template <typename Traits, typename Ops = FullTraversalOps>
class BTree : ...
```

También están documentados los conceptos (`BTreePageConcept`, `BTreeTraitsConcept`), el enum `BTreeStatus`, `BTreePosition`, las políticas de recorrido y los miembros privados importantes (`m_parent`, `m_maxKeysForChilds`, `Run`). Con `EXTRACT_ALL = YES` aparecen también los privados sin comentario.

---

## 1. Qué variante es: árbol B*

La clase implementa un **árbol B\***, que es una **variante del B-Tree** (Knuth): conserva su estructura y sus invariantes, y solo cambia cuánto se llenan las páginas y cómo se reorganizan. Diferencias con el B-Tree clásico de `09_btree.md`:

| | B-Tree clásico | `BTree` del proyecto (B*) |
|---|---|---|
| Llenado mínimo de una página | ~1/2 | **2/3** (`fill_numerator / fill_denominator`) |
| Al desbordarse | divide 1 página en 2 | primero **reparte con una hermana**; si no puede, **divide 2 páginas llenas en 3** |
| Al quedar corta | rota o junta 2 páginas en 1 | primero **pide claves a hermanas**; si no puede, **junta 3 páginas en 2** |
| Capacidad de la raíz | igual que las demás | **`2 * orden + 1`** (le caben dos páginas llenas y la clave que las separa) |

Consecuencia: el árbol queda más compacto (menos páginas, menos altura) a cambio de lógica más compleja.

### Parámetros y fórmulas

Sea `orden` (el `Order` del trait, por defecto **3**, mínimo **3**):

| Concepto | Fórmula | `orden = 3` | `orden = 5` |
|---|---|---|---|
| Máx. claves de página no raíz | `orden` | 3 | 5 |
| Máx. claves de la raíz | `2 * orden + 1` | 7 | 11 |
| Mín. claves de página no raíz | `2 * orden / 3` (división entera) | 2 | 3 |
| Hijos de una página con `n` claves | `n + 1` | | |

Por qué `min_order = 3`: dividir dos páginas llenas en tres debe dejar al menos una clave en cada una (hay un `assert` en `split`).

Invariantes:

1. Las claves de una página están ordenadas según `Compare`.
2. Una página con `n` claves tiene `n + 1` subpáginas (`nullptr` en las hojas).
3. Todas las hojas están a la misma profundidad.
4. Toda página salvo la raíz tiene entre `min_keys` y `orden` claves.
5. **Se admiten claves duplicadas** con `insert`; `try_insert` las rechaza.

---

## 2. Tipos y traits

### 2.1 `BTreeTraits` (`containers/core/traits.h`)

```cpp
template <typename T, typename Comparator = std::less<T>, Count Order = 3, typename R = Ref>
    requires ComparatorFor<Comparator, T> && (Order >= 3)
struct BTreeTraits {
    using value_type = T;                       // la clave
    using ref_type   = R;                       // dato asociado (por defecto Ref)
    using Compare    = Comparator;
    using Node       = GeneralNode<T, R>;       // lo que guarda cada posición
    using Index      = Offset;                  // std::ptrdiff_t, CON signo (ver abajo)
    template <typename E> using Storage = Array<ArrayTraits<E>>;   // arreglo de las páginas
    using Page       = BTreePage<BTreeTraits>;
    template <typename P, TreeOrder O = TreeOrder::InOrder, Bool Reverse = false>
    using Iterator   = BTreeIterator<P, O, Reverse>;
    using ForwardIterator       = Iterator<Page>;
    using BackwardIterator      = Iterator<Page, TreeOrder::InOrder, true>;
    using ConstForwardIterator  = Iterator<const Page>;
    using ConstBackwardIterator = Iterator<const Page, TreeOrder::InOrder, true>;
    static constexpr Index order = Order;
};
```

Puntos clave:

- **`Index` es `std::ptrdiff_t`** (con signo) porque el código pregunta por hermanas `pos - 1` y `pos + 1`, y `pos - 1` puede ser `-1` en el extremo izquierdo (`sibling(-1)` devuelve `nullptr`). Con `size_t` ese `-1` sería un número enorme.
- **`Node = GeneralNode<T, R>`**: cada clave viaja con su referencia. `getValue()` devuelve la clave, `getRef()` el dato asociado.
- El árbol no es un mapa clásico: la **clave** (`value_type`) es lo que se ordena y compara; `ref_type` es un dato adjunto (por ejemplo, el id de fila en un índice SQL).
- `BTreePage` y `BTreeIterator` se **declaran adelantadas** en `traits.h` porque el trait los nombra y ellos a su vez reciben el trait (dependencia circular resuelta con plantillas).

### 2.2 Alias de uso

```cpp
template <typename T, typename Compare = std::less<T>, std::size_t Order = 3>
using BTreeOf = BTree<BTreeTraits<T, Compare, Order>>;
```

```cpp
BTreeOf<int>                          a;        // orden 3, ascendente
BTreeOf<int, std::greater<int>>       b;        // descendente
BTreeOf<std::string, std::less<>, 5>  c;        // páginas de hasta 5 claves
```

### 2.3 `BTree<Traits, Ops>`

```cpp
template <typename Traits, typename Ops = FullTraversalOps>
class BTree : public Ops, public TreeOrderOps
```

- Hereda de **`Ops`** (por defecto `FullTraversalOps`): aporta `call`, `rcall`, `FirstThat`, `RFirstThat`, `ApplyFunction`, `operator<<`, `operator>>` y `print_tree`/`visualize`. También aporta `m_mutex` (un `std::recursive_mutex` vía `LockableOp`).
- Hereda de **`TreeOrderOps`**: aporta `InOrder()`, `PreOrder()`, `PostOrder()` y sus inversos.
- Solo tiene **dos datos**: `Page m_root` (la raíz, que es una página) y `std::size_t m_size`.

> La raíz **no es un puntero**: es un objeto `Page` dentro del árbol. Por eso un árbol vacío ya tiene página raíz (con 0 claves) y `height()` devuelve 0 si `m_size == 0`.

---

## 3. `BTreePage`: la lógica

### 3.1 Datos de una página

```cpp
Keys  m_keys;                 // Array<Node>, tamaño maxKeys + 1
Pages m_pages;                // Array<std::unique_ptr<BTreePage>>, tamaño maxKeys + 2
Index m_count;                // claves realmente usadas
Index m_maxKeys;              // capacidad lógica (orden, o 2*orden+1 en la raíz)
Index m_maxKeysForChilds;     // capacidad de las hijas (= orden del árbol)
PagePtr m_parent;             // padre, nullptr en la raíz
Compare m_comp;
```

- Los vectores tienen **una celda extra** de holgura: una página puede tener temporalmente `maxKeys + 1` claves (estado `overflow`) antes de que el padre la arregle. Por eso `m_keys(maxKeys + 1)` y `m_pages(maxKeys + 2)`.
- **`is_root()`** se detecta así: `m_maxKeysForChilds != m_maxKeys`. Solo la raíz tiene capacidad distinta de la de sus hijas.
- **`m_parent`** permite a los iteradores subir sin pila (ver sección 5).
- Las subpáginas las posee un `std::unique_ptr` (RAII): no hay `new` ni `delete` manual. Liberar una página es soltar su `unique_ptr`, y el constructor de copia en profundidad no necesita rollback porque el vector libera lo ya copiado si algo lanza. `child()` y `sibling()` devuelven punteros crudos **sin dueño** para navegar; los iteradores usan esos.
- `Run` es de solo movimiento (contiene `unique_ptr`): `gather` saca las páginas de los hijos con `std::move` y `fill`/`place` las vuelven a colocar. Una página movida queda en `nullptr`, y eso hace que las asignaciones posteriores no liberen nada por error.

### 3.2 `BTreeStatus`: cómo hablan padre e hija

```cpp
enum class BTreeStatus { ok, overflow, underflow, duplicate, notfound };
```

`insert` y `remove` son **recursivos**: la página baja hasta la hoja, y al volver cada llamada devuelve un estado. El padre mira el estado de su hija y decide cómo reorganizar. La raíz (en `BTree`) es quien reacciona al último estado.

| Estado | Significa | Quién lo reacciona |
|---|---|---|
| `ok` | nada que hacer | |
| `overflow` | la página tiene `maxKeys + 1` claves | el padre (`redistribute1` o `split_child`); si es la raíz, `BTree` llama `split_root()` |
| `underflow` | la página tiene menos de `min_keys` | el padre (`treat_underflow`, luego `merge`) |
| `duplicate` | `try_insert` encontró la clave | `BTree` devuelve `false` |
| `notfound` | `remove` no encontró la clave | `BTree` devuelve `false` |

### 3.3 Búsqueda dentro de una página

```cpp
Index lower_bound(const value_type& key) const;   // primera clave que NO va antes que key
Bool  matches(Index pos, const value_type& key) const;
```

`lower_bound` usa `std::lower_bound` (búsqueda binaria) sobre las `m_count` claves. `equivalent(a, b)` es `!comp(a,b) && !comp(b,a)`: solo se necesita un comparador `<`.

Dos usos del resultado `pos`:

- si `matches(pos, key)` → la clave está en `m_keys[pos]`;
- si no → hay que bajar por `m_pages[pos]` (la subpágina cuyo rango contiene a `key`).

### 3.4 `search`

```cpp
const Node* search(const value_type& key) const {
    Index pos = lower_bound(key);
    if (matches(pos, key)) return &m_keys[pos];
    return m_pages[pos] ? m_pages[pos]->search(key) : nullptr;
}
```

Costo: `O(log_orden n)` páginas × `O(log orden)` por página.

### 3.5 `insert`

```cpp
BTreeStatus insert(const value_type& key, const ref_type& ref, Bool unique) {
    Index pos = lower_bound(key);
    if (unique && matches(pos, key)) return BTreeStatus::duplicate;
    if (!m_pages[pos]) {                              // hoja: insertar aquí
        insert_at(m_keys, Node(key, ref), pos);
        ++m_count;
        return overflow_status();
    }
    BTreeStatus status = m_pages[pos]->insert(key, ref, unique);   // bajar
    if (status != BTreeStatus::overflow) return status;
    if (!redistribute1(pos)) split_child(pos);                     // arreglar hija
    return overflow_status();
}
```

Pasos:

1. Se baja hasta la hoja que corresponde.
2. Se inserta desplazando claves (`insert_at` usa `std::move_backward`).
3. Si la hoja quedó con `maxKeys + 1` claves, devuelve `overflow`.
4. El padre intenta **repartir con una hermana** (`redistribute1`). Si no hay espacio en las hermanas, hace **`split_child`**: divide la hija desbordada y una hermana llena en **3 páginas**.
5. Esa reorganización puede dejar al padre con una clave de más; devuelve `overflow_status()` y el abuelo repite el proceso.
6. Si el desborde llega a la raíz, `BTree::internal_insert` llama `m_root.split_root()`: **el árbol crece un nivel**.

Como la raíz tiene capacidad `2*orden+1`, **para órdenes pequeños el primer split ocurre al insertar la clave nº `2*orden+2`**.

### 3.6 Estructura `Run`: la herramienta de juntar/repartir

```cpp
struct Run { Keys keys; Pages pages; };
```

Una `Run` es una secuencia aplanada: `k` claves y `k + 1` subpáginas. Sirve para:

- **`gather(first, n)`**: vacía `n` hijos consecutivos del padre en una sola `Run`, intercalando las claves del padre que los separaban.
- **`split(run, targets)`**: reparte la `Run` en `split_targets` (3) páginas; devuelve en otra `Run` las 2 claves que suben al padre y las 3 páginas.
- **`fill(run, from, n)`**: copia `n` claves de la `Run` a esta página.
- **`place(pos, up)`**: pone en el padre las claves/páginas resultantes, reemplazando la clave y páginas que se dividieron.

Esto evita duplicar lógica: split, merge y split de la raíz usan las mismas funciones.

### 3.7 `split_child` (2 páginas → 3)

```cpp
void split_child(Index pos) {
    if (pos > 0 && m_pages[pos - 1]->is_full()) --pos;      // elegir la hermana llena
    Run run = gather(pos, split_sources);                                 // vacía las 2 páginas
    Pages targets(split_targets);
    std::move(m_pages.begin() + pos, m_pages.begin() + pos + split_sources, targets.begin());   // reusa las 2 páginas
    Run up = split(run, std::move(targets));                              // la 3ª se crea con new_child()
    place(pos, up);
}
```

El reparto en `split`: con `total` claves (hijas + clave separadora del padre), `share = (total - 2) / 3`. Las dos primeras páginas reciben `share` claves; la tercera, el resto. Suben 2 claves al padre.

### 3.8 `split_root`

La raíz desbordada tiene `2*orden + 2` claves. Se mete todo en una `Run`, se reparte en 3 páginas hijas nuevas (`new_child()`, capacidad = `orden`) y la raíz queda con **2 claves y 3 hijos**. La altura crece en 1.

### 3.9 Redistribución (insertar)

`redistribute1(pos)` tiene dos modos según el estado de la hija `pos`:

- si **está en overflow** (llamada desde `insert`): mira cuál hermana tiene más espacio (`free_cells_of`) y pasa claves hacia ella con `redistribute_r2l` (derecha a izquierda) o `redistribute_l2r`. Si ambas hermanas están llenas, devuelve `false` y se hace split.
- si **está en underflow** (llamada desde `remove`): toma de la hermana que tenga **más claves**, solo si esa hermana tiene sobrante (`has_spare`: más de `min_keys`).

Cada paso de `redistribute_*` es una **rotación a través del padre**: la clave del padre baja a la hermana receptora y la clave extrema de la hija origen sube al padre. Se repite mientras la origen tenga sobrante y la receptora tenga menos claves.

### 3.10 `remove`

```cpp
BTreeStatus remove(const value_type& key) {
    Index pos = lower_bound(key);
    if (matches(pos, key)) {
        if (!m_pages[pos + 1]) {                       // la clave está en una hoja
            remove_at(m_keys, pos); --m_count;
            return underflow_status();
        }
        std::swap(m_keys[pos], m_pages[pos + 1]->first());   // interna: cambiar por su sucesora
        ++pos;
    } else if (!m_pages[pos]) {
        return BTreeStatus::notfound;
    }
    BTreeStatus status = m_pages[pos]->remove(key);        // seguir bajando
    if (status != BTreeStatus::underflow) return status;
    if (treat_underflow(pos)) return BTreeStatus::ok;      // redistribuir con hermanas
    if (is_root() && m_count == split_targets - 1) return merge_root();
    return merge(pos);                                     // juntar 3 → 2
}
```

Casos:

1. **Clave en hoja**: se quita directamente.
2. **Clave en página interna**: se **intercambia con su sucesora** (la primera clave del subárbol derecho, `first()`, que está en su hoja más a la izquierda) y se borra desde ahí; así el borrado siempre ocurre en una hoja.
3. Al volver de la recursión, si la hija quedó en `underflow`:
   - `treat_underflow` = `redistribute1(pos) || redistribute2(pos)`: primero pide a una hermana, luego usa las dos hermanas a la vez. En los extremos, `redistribute1` desplaza `pos` hacia el centro para que `redistribute2` tenga dos hermanas.
   - Si no alcanza, **`merge(pos)`**: junta las 3 hijas alrededor de `pos` en 2 (`gather` de 3 + `fill` de 2) y borra una; el padre pierde una clave y puede quedar en `underflow` (se propaga hacia arriba).
   - Si el padre es la raíz y solo le quedan 2 claves (3 hijas), **`merge_root`** junta las 3 hijas dentro de la raíz: **el árbol pierde un nivel**.

### 3.11 `BTree::remove`, `find` y compañía (fachada)

La fachada solo añade mutex y el contador:

```cpp
void insert(v, ref)        { lock; internal_insert(v, ref, false); }
Bool try_insert(v, ref)    { lock; return internal_insert(v, ref, true); }
Bool remove(v)             { lock; if (m_root.remove(v) == notfound) return false; --m_size; return true; }

[[nodiscard]] std::optional<value_type> find(v)     const   // COPIA de la clave guardada, o nullopt
[[nodiscard]] std::optional<ref_type>   find_ref(v) const   // COPIA de la referencia, o nullopt
[[nodiscard]] Bool contains(v)                      const
```

Cómo funciona cada una:

- **`internal_insert`**: llama a `m_root.insert(...)`. Si el estado es `duplicate`, devuelve `false` sin tocar `m_size`. Si no, incrementa `m_size` y, si la raíz quedó en `overflow`, llama a `m_root.split_root()` (el árbol crece un nivel). `insert` y `try_insert` solo se distinguen por el parámetro `unique`.
- **`remove`**: `m_root.remove(v)` devuelve `notfound` si no existía; cualquier otro estado cuenta como éxito. La raíz **no** tiene mínimo de claves, así que `BTree` no reacciona a un `underflow` suyo; el árbol solo pierde un nivel cuando, estando la raíz con 2 claves (3 hijas), una hija no se puede corregir y entonces `merge_root` las junta en la raíz (ver 3.10).
- **`find` / `find_ref`**: usan `find_node`, que es `m_root.search(v)`. Devuelven un `std::optional` con una **copia** del valor o de la referencia, no un puntero al interior del árbol. Se hizo así a propósito: si otro hilo modifica el árbol justo después de la búsqueda, un puntero quedaría colgando (las claves se mueven entre páginas y las páginas se liberan), mientras que la copia sigue siendo válida. Por eso el concepto `OptionalLookup` (en `traits.h`) exige exactamente este tipo de retorno.
- **`contains`**: es `find_node(v) != nullptr`, sin copiar nada.

Como `find` devuelve la clave guardada y no la que se buscó, con un comparador que considera equivalentes valores distintos (por ejemplo, comparar solo un campo de una estructura) se obtiene el valor realmente almacenado:

```cpp
BTreeOf<int> t;
t.insert(10, 100);
if (auto ref = t.find_ref(10)) std::cout << *ref;   // 100
if (!t.find_ref(11))           std::cout << "no está";
```

### 3.12 Consultas de rango: `seek`, `lower_bound`, `upper_bound`, `range`

Además de buscar una clave exacta, el árbol permite buscar **por posición en el orden**. Esto es lo que usa un índice para consultas del tipo `WHERE clave BETWEEN a AND b`.

**En la página** (`BTreePage::seek`):

```cpp
BTreePosition<const BTreePage> seek(const value_type& key, Bool after) const {
    Index pos = after ? upper_bound(key) : lower_bound(key);
    if (m_pages[pos])
        if (auto below = m_pages[pos]->seek(key, after); below.page) return below;
    return pos < m_count ? BTreePosition<const BTreePage>{this, pos} : BTreePosition<const BTreePage>{};
}
```

- `lower_bound(key)` (privado de la página): primera clave que **no va antes** que `key` (`>= key`).
- `upper_bound(key)` (privado de la página): primera clave que **va después** de `key` (`> key`). Usa `std::upper_bound` con el comparador invertido.
- `seek` baja primero por la subpágina `pos`: si ahí abajo hay una clave candidata, esa es la respuesta, porque todo lo que cuelga de `m_pages[pos]` es menor que `m_keys[pos]`. Si abajo no hay ninguna, la respuesta es la clave `m_keys[pos]` de esta misma página (si existe), y si no, se devuelve una posición sin página, que significa "no hay ninguna" (fin). El resultado es una `BTreePosition`: página + índice.
- Costo: `O(log_orden n)` páginas, igual que `search`.

**En el árbol** (`BTree`):

```cpp
ConstForwardIterator lower_bound(const value_type& value) const;  // primera clave >= value, o end()
ConstForwardIterator upper_bound(const value_type& value) const;  // primera clave  > value, o end()
template <typename Func>
std::size_t range(const value_type& low, const value_type& high, Func&& func) const;
```

- `lower_bound` y `upper_bound` construyen un iterador in-order directamente en la posición que devuelve `seek` (por eso `BTreeIterator` tiene un constructor que recibe una `BTreePosition`). Desde ahí se puede seguir con `++it` y recorrer el resto del árbol en orden.
- `range(low, high, func)` visita con `func(nodo)` todos los elementos con `low <= clave <= high` (según el comparador), **en orden**, y devuelve cuántos visitó. Internamente: `last = upper_bound(high)`, y recorre desde `lower_bound(low)` hasta `last`.
- Si no hay claves dentro del rango (con `low <= high`), `range` devuelve 0 y no llama a `func`.
- **Precondición: `low <= high`.** El bucle termina al llegar a `upper_bound(high)`; si `low > high` y entre ambos hay claves, `lower_bound(low)` queda *después* de `last` y el bucle nunca lo alcanza, así que recorre hasta el final del árbol. Ejemplo con claves `1..9`: `range(5, 1, f)` visita `5 6 7 8 9` y devuelve 5, en vez de 0. (`TestRange` solo prueba `{10, 9}`, donde ambos iteradores coinciden por casualidad.) Hasta que se corrija, quien llame debe garantizar el orden de los extremos.

```cpp
BTreeOf<int> t;
for (int k : {10, 20, 30, 40, 50}) t.insert(k, 0);

auto it = t.lower_bound(25);                 // apunta a 30
auto up = t.upper_bound(30);                 // apunta a 40
t.range(20, 40, [](const auto& n) { std::cout << n.getValue() << ' '; });   // 20 30 40
```

**Cuidado con los hilos**: `lower_bound` y `upper_bound` **no toman el mutex**, igual que `begin()`/`end()`: devuelven iteradores que apuntan al interior del árbol, y no hay forma de proteger un iterador una vez devuelto. Si otro hilo puede modificar el árbol, usar `range`, que sí toma el mutex y hace todo el recorrido dentro de la sección crítica.

El concepto `RangeQueryable` (`traits.h`) describe esta interfaz (`lower_bound`, `upper_bound` y `range`), y `demos/DemoBTree.cpp` comprueba con un `static_assert` que `BTreeOf<TX>` la cumple.

---

## 4. Ejemplo paso a paso (orden 3)

Orden 3 → raíz admite 7 claves; el resto, 3; mínimo por página no raíz: 2.

### 4.1 Insertar 1..7 y luego 8 (split de la raíz)

Del 1 al 7 todo cabe en la raíz (hoja con 7 claves). Al insertar `8` hay 8 claves → `overflow` → `split_root`:

```
Antes (8 claves en la raíz):   [1 2 3 4 5 6 7 8]

total = 8, share = (8 - 2) / 3 = 2
  página 1: 1 2     sube 3
  página 2: 4 5     sube 6
  página 3: 7 8

Después:                 [ 3 | 6 ]
                        /    |    \
                   [1 2]  [4 5]  [7 8]            altura 2
```

### 4.2 Insertar 9 y 10 (redistribución)

`9` entra en `[7 8 9]` (cabe, máximo 3). `10` hace `[7 8 9 10]` → overflow. La hermana izquierda `[4 5]` tiene 1 celda libre, no hay hermana derecha → `redistribute_r2l`: baja `6` a la izquierda y sube `7`:

```
Antes:   [ 3 | 6 ]                 Después:   [ 3 | 7 ]
        /    |    \                          /    |    \
   [1 2]  [4 5]  [7 8 9 10]            [1 2]  [4 5 6]  [8 9 10]
```

### 4.3 Insertar 11 y 12 (split de 2 páginas en 3)

`11` hace `[8 9 10 11]` en overflow, pero la hermana `[4 5 6]` está llena: `redistribute1` falla → `split_child`. Se juntan `[4 5 6] 7 [8 9 10 11]` (8 claves) y se reparten en 3:

```
Antes:   [ 3 | 7 ]                         Después:   [ 3 | 6 | 9 ]
        /    |    \                                  /    |    |    \
   [1 2]  [4 5 6]  [8 9 10 11]                  [1 2]  [4 5]  [7 8]  [10 11]
```

Fíjate que el padre ganó una clave (de 2 a 3). Si el padre excediera su capacidad, el proceso seguiría hacia arriba.

### 4.4 Borrar con fusión de raíz

Estado de 4.1: `[3|6]` con hojas `[1 2] [4 5] [7 8]`. Se borra `1`:

1. La hoja `[2]` queda con 1 clave (< mínimo 2) → `underflow`.
2. `redistribute1`: la hermana `[4 5]` no tiene sobrante (no supera el mínimo) → falla. Se corre `pos` al centro.
3. `redistribute2`: ninguna hermana tiene sobrante → falla.
4. Como el padre es la raíz y tiene 2 claves (3 hijas) → `merge_root`:

```
Antes:     [ 3 | 6 ]                 Después:   [2 3 4 5 6 7 8]
          /    |    \                           (una sola página, altura 1)
       [2]   [4 5]  [7 8]
```

### 4.5 Borrar una clave interna

En `[ 3 | 6 | 9 ]` (4.3) se borra `6`: está en una página interna, así que se **intercambia con su sucesora `7`** (primera clave del subárbol derecho `[7 8]`) y se elimina de la hoja: queda `[8]` con 1 clave → underflow → se corrige con hermanas o se fusiona según el caso.

---

## 5. Iteradores y recorridos

### 5.1 Posición: `BTreePosition`

```cpp
template <typename Page> struct BTreePosition {
    Page* page = nullptr;     // página actual (nullptr = fin)
    Index index = 0;          // clave dentro de la página
};
```

El iterador **solo guarda esto**: página e índice. No usa pila: para volver al padre usa `m_parent`. Por eso no hay `std::stack` ni asignaciones al iterar.

### 5.2 `BTreeIterator<Page, Order, Reverse>`

```cpp
template <typename Page, TreeOrder Order, Bool Reverse>
class BTreeIterator : public GeneralIterator<BTreeIterator<Page, Order, Reverse>, BTreeKeyOf<Page>>
```

- Hereda de `GeneralIterator<BTreeIterator, T>`, una base **CRTP**: aporta `operator*`, `operator->` y `operator==` (compara `m_ptr`). `operator==` recibe dos `Derived`, así que comparar iteradores de tipos distintos no compila.
- **`BTreeKeyOf<Page>`** es el tipo apuntado: `Node` si la página no es const, `const Node` si lo es. Así el iterador de un árbol `const` no deja modificar.
- `operator++` llama `Policy::next(m_pos)` y actualiza `m_ptr` a `&page->key(index, Reverse)`.
- **El iterador final** es el construido con `nullptr` (posición sin página).
- Al desreferenciar se obtiene un **`Node`**, no el valor: usa `it->getValue()` y `it->getRef()`.

### 5.3 Políticas de recorrido

`BTreeTraversalPolicy<Order, Reverse>` define `first(root)` y `next(pos)`. Las tres son especializaciones de la misma base (`BTreeTraversalBase<Reverse>`), con helpers:

| Helper | Qué hace |
|---|---|
| `start(page)` | primera posición de la página, o fin si está vacía |
| `deepest(page)` | baja siempre por la primera subpágina hasta la hoja |
| `next_key(pos)` | siguiente clave de la misma página, o fin |
| `climb(page, found)` | sube por `parent()` hasta que `found(ancestro, posición_de_la_hija)` dé una posición válida |

Las tres políticas:

- **InOrder**: `first` = clave más a la izquierda de la hoja más profunda. `next`: si hay subpágina a la derecha de la clave, baja a su hoja más profunda; si no, siguiente clave de la página; si no, sube hasta un ancestro que aún tenga claves por visitar.
- **PreOrder**: las claves de la página, y luego cada subpágina.
- **PostOrder**: cada subpágina y luego las claves de la página.

### 5.4 Recorrido inverso: el espejo

El recorrido inverso **no es otro algoritmo**: `Reverse = true` hace que `key(i, true)` y `child(i, true)` cuenten desde la derecha:

```cpp
key(i, reverse)   -> m_keys[reverse ? m_count - 1 - i : i]
child(i, reverse) -> m_pages[reverse ? m_count - i : i]
```

Por eso en `TreeOrderOps` se ve esta equivalencia (el espejo de un recorrido es otro recorrido):

| Método | Se implementa como |
|---|---|
| `InOrder()` | InOrder, no inverso |
| `ReverseInOrder()` | InOrder, espejo |
| `PreOrder()` | PreOrder |
| `PostOrder()` | PostOrder |
| `ReversePreOrder()` | PostOrder en espejo |
| `ReversePostOrder()` | PreOrder en espejo |

### 5.5 Iteradores del árbol

```cpp
template <typename Self> auto begin(this Self& self);    // menor clave
template <typename Self> auto end(this Self&);
template <typename Self> auto rbegin(this Self& self);   // mayor clave
template <typename Self> auto rend(this Self&);
```

Usan *deducing this* (C++23): un solo `begin` sirve para árbol const y no const; `IteratorFor<Self, Reverse>` elige `Page` o `const Page`.

```cpp
BTreeOf<int> t;
for (int k : {5, 1, 9, 3}) t.try_insert(k, 0);

for (auto it = t.begin(); it != t.end(); ++it)
    std::cout << it->getValue() << ' ';        // 1 3 5 9

for (auto it = t.rbegin(); it != t.rend(); ++it)
    std::cout << it->getValue() << ' ';        // 9 5 3 1
```

También existen `ForwardIterator`, `BackwardIterator`, `ConstForwardIterator` y `ConstBackwardIterator` como `using` del árbol.

### 5.6 Rangos con `TreeOrderOps`

`traversal<Order, Reverse>()` devuelve un `TreeTraversal` (un rango con `begin()`/`end()`), por lo que se puede usar en un `for` de rango:

```cpp
for (const auto& node : t.InOrder())      std::cout << node.getValue() << ' ';
for (const auto& node : t.ReverseInOrder()) std::cout << node.getValue() << ' ';
for (const auto& node : t.PreOrder())     std::cout << node.getValue() << ' ';
```

`traversal()` es privado; `TreeOrderOps` es `friend` del árbol para poder llamarlo.

### 5.7 Mixins de `FullTraversalOps` (`call`, `ApplyFunction`, etc.)

Heredados de `Ops` (definidos en `traversalops.h`, ver `01_visualizacion.md` y `02_avl_binarytree_iteradores.md` para su firma exacta); trabajan sobre el recorrido en orden del árbol:

```cpp
t.call(f);            // aplica f en orden
t.rcall(f);           // al revés
t.FirstThat(pred);    // primer elemento que cumple pred
t.RFirstThat(pred);   // igual, desde el final
t.ApplyFunction(f);   // permite modificar la clave SIN cambiar su orden relativo
std::cout << t;       // operator<< (PrintableOp)
std::cin  >> t;       // operator>> (ReadableOp): llama a push_back por cada elemento leído
t.save(path); t.load(path);                    // FileOp: guardar/leer en un archivo
t.save_records(path); t.load_records(path);    // FileOp: formato "id valor" por línea
```

`FullTraversalOps` es una lista de mixins (`CallOp`, `RCallOp`, `FirstThatOp`, `RFirstThatOp`, `ApplyFunctionOp`, `PrintableOp`, `ReadableOp`, `VisualOp`, `FileOp`). Todos se escriben contra `begin()/end()/rbegin()/rend()` del árbol, así que `BTree` no implementa nada de esto por su cuenta. `operator>>` y `load*` necesitan `push_back`, que por eso existe en `BTree` (ver sección 8).
> **Cuidado con `ApplyFunction`**: si la función cambia el orden relativo de las claves, se rompe el invariante del árbol (no hay re-balanceo).

### 5.8 Invalidación de iteradores

`insert` y `remove` **mueven claves entre páginas** (desplazan, reparten, juntan), y pueden liberar páginas. **Cualquier iterador existente se considera invalidado** tras modificar el árbol, incluidos los que devuelven `lower_bound` y `upper_bound`.

---

## 6. Visualización: `View`

`BTree::View` adapta el árbol al módulo `visual/visualization.h` (ver `01_visualizacion.md` y `15_visualizacion_y_tui.md`). Cada **página es un nodo** con hasta `orden + 1` hijos:

| Miembro | Para qué |
|---|---|
| `Handle` | `const BTreePage*` |
| `key_separator` | `"|"`, separa las claves de una página en la etiqueta |
| `root()` | página raíz |
| `children(page)` | `size() + 1` subpáginas (en hojas, todas `nullptr`) |
| `valid(page)` | existe y tiene claves |
| `label(os, page)` | escribe `k0|k1|k2` |

Uso (como en `DemoBTree`):

```cpp
tree.print_tree(std::cout);
tree.print_tree(std::cout, visual::Layout::Sideways);
```

Una página de claves `3`, `6` se dibuja como `3|6`.

---

## 7. Concurrencia

`LockableOp` aporta `mutable std::recursive_mutex m_mutex`. En `BTree`:

- todas las operaciones públicas (`insert`, `try_insert`, `remove`, `find`, `find_ref`, `contains`, `clear`, `size`, `height`) toman `std::lock_guard`;
- `swap` usa `std::scoped_lock` sobre los dos mutex (evita interbloqueo);
- el constructor de copia bloquea al origen;
- es *recursive* porque `empty()` llama a `size()` y los recorridos (`call`, etc.) bloquean mientras llaman a funciones del usuario que pueden volver a consultar el árbol.

`BTreePage` **no** tiene mutex: solo es seguro usarla a través de `BTree`.

`find` y `find_ref` devuelven **copias** dentro de un `std::optional`, no punteros al árbol, así que el resultado sigue siendo válido aunque otro hilo modifique el árbol después de la búsqueda.

Lo que **no** está protegido una vez devuelto:

- los iteradores de `begin()`, `end()`, `rbegin()`, `rend()`, `lower_bound()` y `upper_bound()` (no toman el mutex y apuntan al interior del árbol; ver 5.8);
- las referencias que recibe el `func` de `range`, que solo son válidas dentro de esa llamada (`range` sí mantiene el mutex durante todo el recorrido).

`DemoBTree` incluye `DemoRaceCondition` (vía `Demo`: 5 hilos, 200000 elementos, no se pierde ninguno) y `TestBTreeRace` (`try_insert` disputado e insert/remove con lectores concurrentes).

---

## 8. Resumen de la API

```cpp
BTreeOf<int> t;                          // orden 3
BTreeOf<int, std::less<int>, 5> t5;      // orden 5
BTree(Index order)                       // explicit; lanza std::invalid_argument si order < 3
BTreeOf<int> l{{5, 50}, {1, 10}};        // initializer_list de pares (valor, ref): inserta con insert()
BTreeOf<int> copia(t);                   // copia en profundidad (bloquea el mutex del origen)
BTreeOf<int> movido(std::move(t));       // mueve; t queda vacío (con el mismo orden)

t.insert(key, ref);          // admite duplicados
t.try_insert(key, ref);      // false si ya existía
t.push_back(key, ref);       // = insert (necesario para operator>>)
t.remove(key);               // false si no existía
t.find(key);                 // std::optional<value_type>: copia de la clave, o nullopt
t.find_ref(key);             // std::optional<ref_type>:   copia de la ref,   o nullopt
t.contains(key);
t.clear();
t.size();  t.empty();  t.height();  t.order();
t.begin(); t.end(); t.rbegin(); t.rend();
t.lower_bound(key);          // iterador a la primera clave >= key (o end()); sin mutex
t.upper_bound(key);          // iterador a la primera clave  > key (o end()); sin mutex
t.range(low, high, f);       // f(nodo) por cada low <= clave <= high; devuelve cuántos; con mutex (low <= high)
t.InOrder(); t.PreOrder(); t.PostOrder(); /* + Reverse... */
t.print_tree(os);            // visualización
t.swap(other);               // copy-and-swap en operator=
```

| Operación | Costo |
|---|---|
| `find`, `contains`, `find_ref` | `O(log_orden n)` páginas |
| `lower_bound`, `upper_bound` | `O(log_orden n)` páginas |
| `range` | `O(log_orden n + k)`, con `k` = elementos visitados |
| `insert`, `try_insert` | `O(log_orden n)` (más el desplazamiento dentro de páginas, `O(orden)`) |
| `remove` | `O(log_orden n)` |
| Recorrer todo | `O(n)`, sin memoria extra |
| Copia | `O(n)` (copia en profundidad) |

---

## 9. Pruebas

`DemoBTree()` en `demos/DemoBTree.cpp` (se ejecuta con `btree` en `main.cpp`):

1. Corre la demo genérica de árboles con orden ascendente y descendente (`std::greater`).
2. Inserta 62 caracteres en un orden mezclado con `try_insert`, comprobando los invariantes tras **cada** inserción con `CheckTree`.
3. Verifica que un duplicado es rechazado.
4. Imprime el árbol en dos layouts.
5. Busca todas las claves con `find_ref`.
6. Elimina todas en otro orden, comprobando los invariantes tras cada borrado, y que al final el árbol esté vacío.
7. **Persistencia** (antes de borrar): `RoundTrip(tree, ..., "btree.txt")` guarda con `SaveTo`, lee con `LoadFrom` y compara todos los pares (valor, ref) y el orden. Además `TestBTreePersistence` prueba casos límite: vacío, un elemento, duplicados, negativos, distintos órdenes, otro comparador y texto inválido.
8. **Rangos** (`TestRange`, orden 4): inserta 2000 claves mezcladas y compara `lower_bound`/`upper_bound` para cada sonda de -2 a 3003 contra `std::lower_bound`/`std::upper_bound` sobre un vector ordenado, incluido el árbol vacío; luego compara `range` con un filtro lineal en varios intervalos. Solo prueba `low <= high` (más el caso `{10, 9}`, que no detecta el problema descrito en 3.12).
9. **Concurrencia**: `DemoRaceCondition<BTreeOf<TX>>` desde `Demo` (5 hilos, 200000 elementos, ninguna inserción se pierde) y `TestBTreeRace` (`try_insert` disputado, escritores con lectores).

Además, `DemoFiles` guarda y recarga el árbol con `save/load` y `save_records/load_records`, y la demo genérica del paso 1 comprueba que `BTreeOf` cumple los conceptos `OptionalLookup`, `RangeQueryable` y `BTreePageConcept` (`static_assert` en `demos/DemoBTree.cpp`).

---

## 10. Preguntas típicas

**¿Por qué la raíz tiene capacidad distinta?** Para que el primer split sea de 1 página a 3 hijas sin romper el mínimo de 2/3: con `2*orden+2` claves se obtienen tres páginas con `share` claves cada una.

**¿Por qué hay una celda extra en los vectores?** Para permitir el estado `overflow` (una clave de más) sin reasignar; el padre lo corrige inmediatamente después.

**¿Por qué se borra intercambiando con la sucesora?** Así el borrado real siempre es en una hoja, y solo hay que tratar `underflow` hacia arriba.

**¿Qué pasa con claves duplicadas?** `insert` las admite (quedan consecutivas); `find` devuelve una cualquiera de las equivalentes; `remove` borra una.

**¿Por qué no hay pila en el iterador?** Cada página guarda `m_parent`, y `climb` sube por ahí. La posición actual es solo (página, índice).

**¿Por qué `find` devuelve una copia y no un puntero?** Porque `insert`/`remove` mueven claves y liberan páginas; un puntero al interior quedaría inválido si otro hilo modifica el árbol. El `std::optional` es una copia independiente.

**¿Qué diferencia hay entre `lower_bound` y `upper_bound`?** Con claves `10 20 30` y `20` como argumento: `lower_bound(20)` apunta a `20` (primera `>=`), `upper_bound(20)` apunta a `30` (primera `>`). Por eso `range(low, high)` va de `lower_bound(low)` hasta `upper_bound(high)` sin incluir este último, lo que deja `high` incluido.

**¿Por qué `Index` con signo?** Se consultan hermanas en `pos - 1`, que puede ser `-1`.
