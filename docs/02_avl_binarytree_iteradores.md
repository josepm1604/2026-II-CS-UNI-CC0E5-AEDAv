# `BinaryTree`, `AVLTree` y los iteradores de árbol

Archivos: `containers/trees/binarytree.h`, `containers/trees/avl.h`, `containers/trees/binarytreeiterator.h`, `containers/core/GeneralIterator.h`, `containers/core/traits.h`, `containers/aliases.h`.

Este documento explica cómo está construido el árbol binario de búsqueda (BST), cómo el AVL **reutiliza** todo ese código y solo agrega el balanceo, y cómo funcionan los iteradores que recorren el árbol en los 6 órdenes sin usar pila ni recursión.

---

## 1. Mapa general

```mermaid
classDiagram
    class GeneralNode~T~ {
        T m_value
        Ref m_ref
    }
    class BinaryTreeNode~T, Derived~ {
        Node* m_pChild[2]
        Node* m_pParent
    }
    class AVLNode~T~ {
        int m_balance
    }
    class SearchTraversalOps {
        call, FirstThat, lectura y escritura, print_tree
    }
    class BinaryTree~Traits~ {
        Node* m_root
        size_t m_size
        insert, insert_unique, remove, find, contains
        InOrder, PreOrder, PostOrder y sus inversos
        #after_insert() virtual
        #after_remove() virtual
        #replacement() virtual
        #height(Node*) virtual
        #print_node() virtual
        #rotate()
    }
    class AVLTree~Traits~ {
        after_insert() override
        after_remove() override
        replacement() override
        height(Node*) override
        print_node() override
        -rotate() -redistribute()
    }
    GeneralNode <|-- BinaryTreeNode
    BinaryTreeNode <|-- AVLNode
    SearchTraversalOps <|-- BinaryTree
    BinaryTree <|-- AVLTree
```

Y los alias que se usan en el resto del código (`aliases.h`, `traits.h`):

```cpp
template <typename T, typename Comparator = std::less<T>,
          typename NodeType = BinaryTreeNode<T, void>>
struct BinaryTreeTraits {
    using value_type       = T;
    using Node             = NodeType;
    using Compare          = Comparator;
    using ForwardIterator  = BinaryTreeIterator<const Node>;                           // inorden
    using BackwardIterator = BinaryTreeIterator<const Node, TreeOrder::InOrder, true>; // inorden inverso
};

template <typename T, typename Comparator = std::less<T>>
using AVLTraits = BinaryTreeTraits<T, Comparator, AVLNode<T>>;

// aliases.h
template <typename T, typename Compare = std::less<T>>
using BinarySearchTree = BinaryTree<BinaryTreeTraits<T, Compare>>;

template <typename T, typename Compare = std::less<T>>
using AVLSearchTree = AVLTree<AVLTraits<T, Compare>>;
```

Los **traits** son un "paquete de tipos". El árbol no decide qué nodo, qué iterador ni qué orden usar: los toma del `Traits` que recibe. Lo que distingue a los traits del BST de los del AVL es el tipo de nodo (`AVLTraits` es `BinaryTreeTraits` con `AVLNode<T>`); el orden lo decide el `Compare`. Esta idea del comparador en los traits viene de la versión del árbol de la rama del profesor, y es la misma que ya usaban las listas.

No hay alias separados para el orden descendente: se pasa el comparador.

```cpp
BinarySearchTree<int>                     asc;   // std::less<int>
BinarySearchTree<int, std::greater<int>>  desc;
AVLSearchTree<int, std::greater<int>>     avlDesc;
```

### Los mixins se pueden elegir

Todos los contenedores reciben un último parámetro `Ops` con un valor por defecto:

```cpp
template <typename Traits, typename Ops = SearchTraversalOps> class BinaryTree : public Ops;
template <typename Traits, typename Ops = SearchTraversalOps> class AVLTree    : public BinaryTree<Traits, Ops>;
```

Con el valor por defecto todo sigue igual, pero se puede armar un contenedor con solo algunas capacidades. Por ejemplo, un AVL que se imprime y se dibuja, pero que no se puede leer con `>>`:

```cpp
using ReadOnlyTree = AVLTree<AVLTraits<int>, TraversalOps<CallOp, PrintableOp, VisualOp>>;
```

Como la base `Ops` ahora depende de un parámetro de plantilla, dentro de la clase el mutex se escribe `this->m_mutex`.

---

## 2. Los nodos

### 2.1 `BinaryTreeNode<T, Derived>`

```cpp
template <typename Self, typename Derived>
using NodeSelf = std::conditional_t<std::is_void_v<Derived>, Self, Derived>;

template <typename T, typename Derived = void>
class BinaryTreeNode : public GeneralNode<T> {
public:
    using Node = NodeSelf<BinaryTreeNode<T>, Derived>;
    using NodePtr = Node*;

    NodePtr m_pChild[2] = {nullptr, nullptr};
    NodePtr m_pParent = nullptr;
};
```

- Hereda de `GeneralNode<T>` el valor (`m_value`) y la referencia (`m_ref`), y con ellos el `operator<<`/`>>` que imprime `(valor,ref)`.
- **Los hijos son un arreglo `m_pChild[2]`** y no `left`/`right`. Esto es clave en todo el diseño: el lado se elige con un `bool` (`m_pChild[value > actual]`), así que **un mismo código sirve para los dos lados**. Las rotaciones, los recorridos inversos y el reemplazo en `remove` usan este truco.
- **`m_pParent`** permite subir por el árbol. Lo usan los iteradores (que así no necesitan pila) y los rebalanceos del AVL, que suben desde el nodo insertado o borrado.

### 2.2 ¿Por qué el parámetro `Derived`? (CRTP en el nodo)

Si `AVLNode` heredara de un `BinaryTreeNode<T>` común, sus punteros `m_pChild` serían `BinaryTreeNode<T>*`, y cada vez que el AVL quisiera leer `m_balance` de un hijo tendría que hacer un `static_cast`.

`NodeSelf` lo resuelve:
- `BinaryTreeNode<T, void>` → `Node` es `BinaryTreeNode<T>` (el nodo del BST normal).
- `BinaryTreeNode<T, AVLNode<T>>` → `Node` es `AVLNode<T>`.

```cpp
template <typename T> class AVLNode : public BinaryTreeNode<T, AVLNode<T>> {
public:
    using Parent = BinaryTreeNode<T, AVLNode<T>>;
    using Parent::Parent;
    int m_balance = 0;
};
```

Así, en un `AVLNode`, `m_pChild[0]` ya es un `AVLNode*` y se puede escribir `node->m_pChild[1]->m_balance` directamente. El nodo "se pasa a sí mismo" a su base: es el patrón **CRTP** (*Curiously Recurring Template Pattern*).

`m_balance` = altura(subárbol derecho) − altura(subárbol izquierdo). En un AVL válido siempre vale −1, 0 o +1.

---

## 3. `BinaryTree`: el BST base

### 3.1 Estado

```cpp
NodePtr m_root = nullptr;
std::size_t m_size = 0;
```

El `m_mutex` viene heredado de `SearchTraversalOps` → `LockableOp`. Todas las operaciones públicas lo bloquean.

### 3.2 Inserción

```cpp
std::pair<NodePtr, bool> internal_insert(const value_type& value, Ref ref, bool unique) {
    NodePtr* slot = &m_root;
    NodePtr parent = nullptr;
    while (*slot) {
        parent = *slot;
        if (unique && equivalent(value, parent->getValue())) return {parent, false};
        slot = &parent->m_pChild[m_comp(parent->getValue(), value)];
    }
    NodePtr node = new Node(value, ref);
    node->m_pParent = parent;
    *slot = node;
    ++m_size;
    after_insert(node);
    return {node, true};
}
```

- **Puntero a puntero (`NodePtr* slot`):** en vez de recordar "el padre y si voy a la izquierda o a la derecha", se guarda la **dirección del enlace** donde va el nuevo nodo. Al llegar a un enlace nulo, `*slot = node` lo engancha, sea `m_root` o el hijo de alguien. Así la raíz no es un caso especial.
- `m_pChild[m_comp(parent->getValue(), value)]`: si el nodo actual va **antes** que el valor según el comparador, el valor va a la derecha; si no, a la izquierda. Con `std::less` es lo mismo que `value > parent`. Los valores equivalentes van a la izquierda.
- **Equivalencia en vez de `==`:** como el orden lo define `Compare`, dos valores son "iguales" cuando ninguno va antes que el otro: `!m_comp(a, b) && !m_comp(b, a)`. Es el mismo criterio que usan `std::set` y `std::map`.
- `unique`: si encuentra un valor igual, no inserta y devuelve el existente. Es lo que usa `insert_unique` y, con él, la `HashTable`.
- Al final llama a **`after_insert(node)`**, un *hook* virtual que en el BST no hace nada y en el AVL rebalancea.

API pública:

```cpp
void insert(const value_type& value, Ref ref);                                // permite repetidos
std::pair<value_type*, bool> insert_unique(const value_type& value, Ref ref); // no permite repetidos
void push_back(const value_type& value, Ref ref) { insert(value, ref); }      // para fill_from y operator>>
bool contains(const value_type& value) const;
template <typename Self> auto find(this Self& self, const value_type& value); // value_type* o const value_type*
```

`find` usa *deducing this* (C++23): una sola función sirve para árboles `const` y no `const`. Si `Self` es `const`, devuelve `const value_type*`; si no, `value_type*`. Devuelve `nullptr` si no lo encuentra.

`push_back` existe para que el árbol tenga la **misma interfaz que los contenedores lineales**. `fill_from`, `operator>>` y los demos llaman a `push_back` sin saber que es un árbol.

### 3.3 Borrado

```cpp
bool remove(const value_type& value) {
    std::lock_guard lock(this->m_mutex);
    NodePtr node = find_node(value);
    if (!node) return false;
    if (node->m_pChild[0] && node->m_pChild[1]) {
        NodePtr repl = replacement(node);
        static_cast<GeneralNode<value_type>&>(*node) = *repl;
        node = repl;
    }
    NodePtr child = node->m_pChild[0] ? node->m_pChild[0] : node->m_pChild[1];
    NodePtr parent = node->m_pParent;
    bool side = side_of(node);
    link_of(node) = child;
    if (child) child->m_pParent = parent;
    delete node;
    --m_size;
    after_remove(parent, side);
    return true;
}
```

1. **Dos hijos:** no se borra ese nodo físicamente. Se busca un **reemplazo** (el sucesor o el predecesor, según el hook `replacement`) y se copia su dato encima. `static_cast<GeneralNode&>(*node) = *repl` copia **solo la parte `GeneralNode`** (valor y ref) y deja intactos los punteros y el `m_balance`. Después se pasa a borrar el reemplazo, que tiene como máximo un hijo.
2. **Cero o un hijo:** el hijo (o `nullptr`) ocupa el lugar del nodo. `link_of(node)` devuelve **por referencia** el puntero que apunta a `node`: `m_root` o `padre->m_pChild[lado]`. Al asignarle algo, se re-engancha el árbol.
3. Se avisa a `after_remove(parent, side)` desde qué padre y de qué lado bajó la altura.

```cpp
static bool side_of(const Node* node) {
    return node->m_pParent && node->m_pParent->m_pChild[1] == node;
}

NodePtr& link_of(NodePtr node) {
    return node->m_pParent ? node->m_pParent->m_pChild[side_of(node)] : m_root;
}
```

`side_of(node)` dice de qué lado de su padre cuelga un nodo (`true` = derecho; la raíz da `false`). Es `protected` y la usan `remove`, `link_of` y los hooks del AVL.

### 3.4 Rotación genérica

```cpp
NodePtr rotate(NodePtr x, bool dir) {
    NodePtr y = x->m_pChild[!dir];
    x->m_pChild[!dir] = y->m_pChild[dir];
    if (y->m_pChild[dir]) y->m_pChild[dir]->m_pParent = x;
    link_of(x) = y;
    y->m_pParent = x->m_pParent;
    y->m_pChild[dir] = x;
    x->m_pParent = y;
    return y;
}
```

`dir` es **hacia dónde baja `x`**. `rotate(x, 0)` es la rotación a la izquierda (sube el hijo derecho) y `rotate(x, 1)`, la rotación a la derecha. Gracias a `m_pChild[2]`, las dos rotaciones son **la misma función**, con `dir` y `!dir` intercambiados.

```
rotate(x, 0)  (izquierda)

    x                 y
   / \               / \
  a   y      →      x   c
     / \           / \
    b   c         a   b
```

Está en `BinaryTree` (protegida) porque es una operación sobre la estructura del árbol, aunque el BST simple no la use. El AVL la reutiliza.

### 3.5 Los *hooks* virtuales (patrón Template Method)

```cpp
protected:
    virtual void after_insert(NodePtr) {}
    virtual void after_remove(NodePtr, bool) {}
    virtual NodePtr replacement(NodePtr node) const { return extreme(node->m_pChild[1], 0); }
    virtual void print_node(std::ostream& os, const Node& node) const { os << node; }
    virtual std::size_t height(const Node* node) const { /* recursiva, O(n) */ }
```

`BinaryTree` implementa los **algoritmos completos** (insertar, borrar, buscar, recorrer) y deja "huecos" en los puntos donde una variante necesita hacer algo distinto. Este es el patrón **Template Method**.

| Hook | BST | AVL |
|---|---|---|
| `after_insert(node)` | nada | actualiza balances y rota |
| `after_remove(parent, side)` | nada | actualiza balances y rota |
| `replacement(node)` | sucesor (mínimo del subárbol derecho) | toma del lado más pesado |
| `height(node)` | recursiva, O(n) | baja por el lado más pesado, O(log n) |
| `print_node(os, node)` | `(v,ref)` | `(v,ref)[balance]` |

`extreme(node, side)` (en `binarytreeiterator.h`) baja siempre por el mismo lado: `extreme(n, 0)` es el mínimo y `extreme(n, 1)`, el máximo.

### 3.6 Copia, movimiento y destrucción

```cpp
static NodePtr clone(const Node* source, NodePtr parent = nullptr) {
    if (!source) return nullptr;
    std::unique_ptr<Node, decltype(&destroy)> copy(new Node(*source), &destroy);
    copy->m_pParent = parent;
    copy->m_pChild[0] = copy->m_pChild[1] = nullptr;
    copy->m_pChild[0] = clone(source->m_pChild[0], copy.get());
    copy->m_pChild[1] = clone(source->m_pChild[1], copy.get());
    return copy.release();
}

BinaryTree(const BinaryTree& other) {
    std::lock_guard lock(other.m_mutex);
    m_root = clone(other.m_root);
    m_size = other.m_size;
}

BinaryTree(BinaryTree&& other) noexcept { swap(other); }

void swap(BinaryTree& other) noexcept {
    if (this == &other) return;
    std::scoped_lock lock(this->m_mutex, other.m_mutex);
    std::swap(m_root, other.m_root);
    std::swap(m_size, other.m_size);
}
```

- **Copia:** `clone` duplica el árbol recursivamente con `new Node(*source)`, que también copia `m_balance` en el AVL, y reconstruye los `m_pParent`. Cada copia parcial vive en un `unique_ptr` cuyo *deleter* es `destroy`: si un `new` falla a mitad del proceso, el `unique_ptr` destruye lo que ya se copió de ese subárbol y la excepción sigue subiendo. No hay fugas y no hace falta ningún `try/catch`. Al terminar, `release()` entrega el puntero. El constructor de copia bloquea el mutex del **origen** mientras lo recorre.
- **Movimiento:** el constructor de movimiento parte de un árbol vacío y hace `swap(other)`, así que el otro queda vacío. `swap` es público, intercambia `m_root` y `m_size` y bloquea **los dos** mutex a la vez con `std::scoped_lock`, que evita el *deadlock* si dos hilos intercambian los mismos árboles en sentido contrario. Está marcado `noexcept`, así que un `std::vector` de árboles los **mueve** al crecer en lugar de copiarlos.
- **Asignación:** `operator=(BinaryTree other) noexcept` recibe **por valor** (*copy-and-swap*): la copia (o el movimiento) ocurre al pasar el parámetro, y luego solo se intercambia. Así es seguro ante excepciones y también ante la autoasignación.
- **Destructor `virtual`:** necesario porque `AVLTree` hereda de `BinaryTree`.

---

## 4. `AVLTree`: lo que agrega

`AVLTree` **no reescribe** ni insertar, ni borrar, ni buscar, ni recorrer, ni dibujar. Solo implementa los hooks.

### 4.1 Encabezado

```cpp
template <typename Traits, typename Ops = SearchTraversalOps>
class AVLTree : public BinaryTree<Traits, Ops> {
public:
    using Parent = BinaryTree<Traits, Ops>;
    using typename Parent::value_type;
    using typename Parent::Node;
    using typename Parent::NodePtr;
    using Parent::height;

    AVLTree() = default;
    AVLTree(std::initializer_list<std::pair<value_type, Ref>> values) { fill_from(*this, values); }
```

- **`using typename Parent::...`:** como `BinaryTree<Traits>` depende del parámetro de plantilla, el compilador no busca nombres en esa base automáticamente. Hay que traerlos con `using`.
- **`using Parent::height;`:** el AVL sobrescribe `height(const Node*)`. En C++, declarar una función con un nombre en la clase derivada **oculta todas** las sobrecargas con ese nombre de la base, incluida la pública `height()` sin argumentos. Este `using` la vuelve a hacer visible.
- **¿Por qué se vuelve a declarar el constructor con `initializer_list` en vez de heredarlo con `using Parent::Parent`?** Porque `fill_from` inserta llamando a `after_insert`, que es virtual. **Dentro del constructor de `BinaryTree`, el objeto todavía es un `BinaryTree`**: las llamadas virtuales van a las versiones de la base, que no hacen nada. Con el constructor heredado, el árbol quedaría sin balancear y con todos los `m_balance` en 0, es decir, corrupto. Declarado en `AVLTree`, el cuerpo corre cuando el objeto ya es un `AVLTree`, y `after_insert` rebalancea.

### 4.2 Después de insertar

```cpp
void after_insert(NodePtr node) override {
    for (; node->m_pParent; node = node->m_pParent) {
        NodePtr parent = node->m_pParent;
        parent->m_balance += side_of(node) ? 1 : -1;
        if (parent->m_balance == 0) return;
        if (std::abs(parent->m_balance) == 2) {
            redistribute(parent);
            return;
        }
    }
}
```

Se sube desde el nodo nuevo. En cada ancestro, su subárbol del lado de `node` creció en 1:

| Nuevo balance | Significado | Acción |
|---|---|---|
| `0` | El lado más corto se igualó: la altura del ancestro **no** cambió | parar |
| `±1` | Estaba en 0 y ahora está inclinado: la altura **sí** creció | seguir subiendo |
| `±2` | Se rompió la condición AVL | rotar y parar (después de rotar en una inserción, la altura vuelve a la que tenía antes) |

### 4.3 Después de borrar

```cpp
void after_remove(NodePtr parent, bool side) override {
    for (; parent; side = side_of(parent), parent = parent->m_pParent) {
        parent->m_balance -= side ? 1 : -1;
        if (std::abs(parent->m_balance) == 1) return;
        if (std::abs(parent->m_balance) == 2) {
            parent = redistribute(parent);
            if (parent->m_balance != 0) return;
        }
    }
}
```

El paso del `for` sube un nivel: primero calcula de qué lado cuelga `parent` y después pasa a su padre. Después de una rotación, `parent` ya es la nueva raíz del subárbol, así que se sube desde ella. `side_of` se hace visible en el AVL con `using Parent::side_of;`.

Ahora el subárbol del lado `side` **se acortó**:

| Nuevo balance | Significado | Acción |
|---|---|---|
| `±1` | Antes estaba en 0: la altura del ancestro no cambió | parar |
| `0` | Antes estaba inclinado hacia el lado borrado: la altura **bajó** | seguir subiendo |
| `±2` | Se rompió la condición AVL | rotar. Si la nueva raíz quedó con balance ≠ 0, la altura no cambió y se para; si quedó en 0, la altura bajó y se sigue subiendo |

A diferencia de la inserción, **un borrado puede necesitar rotaciones en varios niveles**.

### 4.4 Elegir el reemplazo

```cpp
NodePtr replacement(NodePtr node) const override {
    bool side = node->m_balance >= 0;
    return extreme(node->m_pChild[side], !side);
}
```

Si el nodo está cargado a la derecha (o equilibrado), usa el sucesor (el mínimo de la derecha); si está cargado a la izquierda, usa el predecesor (el máximo de la izquierda). Así el borrado le quita altura al lado **más pesado**, lo que tiende a reducir las rotaciones necesarias.

### 4.5 Rotación con actualización de balances

```cpp
NodePtr rotate(NodePtr x, bool dir) {
    NodePtr y = Parent::rotate(x, dir);
    int s = dir ? -1 : 1;
    int bx = s * x->m_balance;
    int by = s * y->m_balance;
    bx = bx - 1 - std::max(by, 0);
    by = by - 1 + std::min(bx, 0);
    x->m_balance = s * bx;
    y->m_balance = s * by;
    return y;
}
```

- Primero reutiliza la rotación de la base, que solo cambia punteros.
- Después recalcula los balances **sin calcular alturas**, con las fórmulas clásicas de la rotación a la izquierda:
  - `bx' = bx − 1 − max(by, 0)`
  - `by' = by − 1 + min(bx', 0)`
- **El truco de `s`:** la rotación a la derecha es el espejo de la izquierda, y en el espejo los balances cambian de signo. Multiplicar por `s = −1` "refleja" los balances, se aplica la misma fórmula y se vuelve a reflejar. **Una sola fórmula sirve para los dos sentidos.**

### 4.6 Redistribuir (los 4 casos en 4 líneas)

```cpp
NodePtr redistribute(NodePtr x) {
    bool heavy = x->m_balance > 0;
    NodePtr child = x->m_pChild[heavy];
    if (child->m_balance * x->m_balance < 0)
        rotate(child, heavy);
    return rotate(x, !heavy);
}
```

- `heavy`: el lado cargado (`true` = derecho).
- `child`: el hijo de ese lado.
- Si `child` está inclinado **hacia el lado contrario** (los signos son opuestos, así que su producto es < 0), es un caso "zig-zag" (LR o RL): primero se rota `child` para enderezarlo.
- Después se rota `x` hacia el lado liviano.

| Caso clásico | `heavy` | ¿Rotación doble? |
|---|---|---|
| LL | izquierda | no → `rotate(x, 1)` |
| RR | derecha | no → `rotate(x, 0)` |
| LR | izquierda | sí → `rotate(child, 0)`, luego `rotate(x, 1)` |
| RL | derecha | sí → `rotate(child, 1)`, luego `rotate(x, 0)` |

Los cuatro casos de los libros quedan en una sola función porque el lado es un `bool`.

### 4.7 Altura en O(log n)

```cpp
std::size_t height(const Node* node) const override {
    std::size_t h = 0;
    for (; node; ++h)
        node = node->m_pChild[node->m_balance > 0];
    return h;
}
```

El camino más largo siempre baja por el hijo **más alto** (o por cualquiera, si están iguales), y el balance dice cuál es. Con eso basta un solo camino de la raíz a una hoja, en lugar de recorrer los n nodos.

### 4.8 Resultado

Insertando 1..15 **en orden** (salida real de `TestTreeHeight`):

- BST: `altura = 15`, una lista degenerada.
- AVL: `altura = 4`, perfectamente balanceado:

```
                                           (8,80)[0]
                      ┌────────────────────────┴────────────────────────┐
                  (4,40)[0]                                        (12,120)[0]
          ┌───────────┴───────────┐                       ┌─────────────┴─────────────┐
      (2,20)[0]               (6,60)[0]              (10,100)[0]                 (14,140)[0]
    ┌─────┴─────┐           ┌─────┴─────┐           ┌─────┴──────┐             ┌──────┴──────┐
(1,10)[0]   (3,30)[0]   (5,50)[0]   (7,70)[0]   (9,90)[0]   (11,110)[0]   (13,130)[0]   (15,150)[0]
```

### 4.9 Ver cada rotación: `./main avl-steps`

`DemoAVLStepByStep` inserta 10, 20, 30, 40, 50, 25, 5, 4, 8, 7 y luego borra 50, 40, 4, 30. En cada paso, si el árbol se habría desbalanceado, muestra cómo quedaría **sin** rebalancear, marca el nodo con `<...>`, dice qué caso es (LL, RR, LR o RL) y qué rotaciones se hacen, y después dibuja el AVL real:

```
insert(30)
Como quedaria sin balancear:
<10[+2]>
    └──┐
    20[+1]
       └──┐
        30[0]
Nodo 10 desbalanceado (factor +2), cargado a la derecha
Caso RR: rotacion simple a la izquierda en 10
Luego de rebalancear:
    20[0]
  ┌───┴───┐
10[0]   30[0]
```

El "árbol sin balancear" es una copia hecha con un `BinaryTree` normal (la clase `Unbalanced` de `Demos.cpp`), que calcula los balances a partir de las alturas. Ver `04_demos_concepts.md`.

---

## 5. Los iteradores (`binarytreeiterator.h`)

### 5.1 Base CRTP: `GeneralIterator`

```cpp
template <typename Derived, typename T>
class GeneralIterator {
public:
    using iterator_category = std::forward_iterator_tag;
    using value_type = T;  using pointer = T*;  using reference = T&;  ...
protected:
    pointer m_ptr;
    pointer m_pStart;
public:
    GeneralIterator(pointer ptr) : m_ptr(ptr), m_pStart(ptr) {}
    value_type& operator*() const { return *m_ptr; }
    pointer operator->() const { return m_ptr; }
    friend bool operator==(const Derived& a, const Derived& b) { return a.m_ptr == b.m_ptr; }
};
```

Todos los iteradores del proyecto (Vector, listas, árbol) comparten `*`, `->` y `==`. El `!=` no se escribe: C++20 lo genera a partir de `==`. Cada uno solo implementa su propio `operator++`. `Derived` se usa para que `==` compare iteradores del **mismo tipo concreto**. `m_pStart` lo usan las listas circulares para saber cuándo se completa una vuelta; el árbol no lo usa.

### 5.2 `BinaryTreeIterator<Node, Order, Reverse>`

```cpp
template <typename Node, TreeOrder Order = TreeOrder::InOrder, bool Reverse = false>
class BinaryTreeIterator : public GeneralIterator<BinaryTreeIterator<Node, Order, Reverse>, Node> {
    using Policy = TraversalPolicy<Order, Reverse>;
public:
    BinaryTreeIterator(Node* root = nullptr) : Parent(Policy::first(root)) {}
    BinaryTreeIterator& operator++() {
        Parent::m_ptr = Policy::next(Parent::m_ptr);
        return *this;
    }
};
```

El iterador es solo un puntero al nodo actual. Delega todo en una **policy** elegida al compilar:
- `Policy::first(root)`: el primer nodo del recorrido.
- `Policy::next(cur)`: el siguiente nodo, o `nullptr` al terminar.

El `end()` es simplemente `BinaryTreeIterator(nullptr)`: `first(nullptr)` devuelve `nullptr`.

Los árboles usan `BinaryTreeIterator<const Node>`: los nodos se ven como **solo lectura**. Si se pudiera modificar un valor a través del iterador, se rompería el orden del BST.

**Sin pila ni recursión:** como cada nodo tiene `m_pParent`, el iterador sabe volver hacia arriba. Ocupa O(1) memoria y un recorrido completo es O(n), porque cada arista se recorre como máximo dos veces, una al bajar y otra al subir.

### 5.3 `L` y `R`: un solo código para los dos sentidos

```cpp
template <bool Reverse>
struct TraversalBase {
    static constexpr bool L = Reverse;
    static constexpr bool R = !Reverse;

    template <typename Node>
    static Node* firstChild(Node* cur) {
        return cur->m_pChild[L] ? cur->m_pChild[L] : cur->m_pChild[R];
    }

    template <typename Node>
    static Node* deepest(Node* cur) {
        while (cur && (cur->m_pChild[L] || cur->m_pChild[R]))
            cur = firstChild(cur);
        return cur;
    }
};
```

Los algoritmos se escriben con "izquierda" = `m_pChild[L]` y "derecha" = `m_pChild[R]`:
- Normal (`Reverse = false`): `L = 0`, `R = 1`.
- Inverso (`Reverse = true`): `L = 1`, `R = 0`. Es **el mismo algoritmo sobre el árbol espejo**.

Funciones auxiliares:
- `firstChild(cur)`: el primer hijo que existe, empezando por `L`.
- `deepest(cur)`: baja siempre por el "primer hijo" hasta una hoja. Es el primer nodo del postorden.

### 5.4 Las tres policies

Las tres especializaciones heredan de `TraversalBase<Reverse>`. Como esa base **depende de un parámetro de plantilla**, sus nombres no se ven automáticamente desde la derivada. Por eso cada una repite:

```cpp
using Base = TraversalBase<Reverse>;
using Base::L;
using Base::R;
```

y llama a `Base::firstChild` / `Base::deepest`. Otra opción sería una sola `TraversalPolicy` que elija el orden con `if constexpr (Order == ...)`: así `L`, `R` y las funciones auxiliares se declaran una sola vez, sin base.

Ejemplos sobre este árbol:

```
          50
       /      \
     30        70
    /  \      /  \
  20    40  60    80
       /      \
     35        65
```

#### InOrder (izquierda, nodo, derecha)

```cpp
static Node* first(Node* root) { return extreme(root, L); }

static Node* next(Node* cur) {
    if (cur->m_pChild[R])
        return extreme(cur->m_pChild[R], L);
    Node* p = cur->m_pParent;
    while (p && cur == p->m_pChild[R]) {
        cur = p;
        p = p->m_pParent;
    }
    return p;
}
```

- **Primero:** el extremo izquierdo (20).
- **Siguiente:**
  - Si tiene hijo derecho → el mínimo de ese subárbol (de 30 → 35).
  - Si no → subir mientras se viene **desde la derecha**. El primer ancestro al que se llega desde la izquierda es el siguiente (de 40 se sube a 30, desde la derecha; de 30 se sube a 50, desde la izquierda → 50).
- Resultado: 20 30 35 40 50 60 65 70 80.

#### PreOrder (nodo, izquierda, derecha)

```cpp
static Node* first(Node* root) { return root; }

static Node* next(Node* cur) {
    if (cur->m_pChild[L] || cur->m_pChild[R])
        return Base::firstChild(cur);
    Node* p = cur->m_pParent;
    while (p && (cur == p->m_pChild[R] || !p->m_pChild[R])) {
        cur = p;
        p = p->m_pParent;
    }
    return p ? p->m_pChild[R] : nullptr;
}
```

- **Primero:** la raíz.
- **Siguiente:**
  - Si tiene hijos → el primero (izquierdo si existe, si no el derecho).
  - Si es hoja → subir hasta encontrar un ancestro con un hijo derecho **pendiente**: uno al que se llegó desde la izquierda y que tiene hijo derecho. Ese hijo derecho es el siguiente. Se sigue subiendo mientras se venga desde la derecha o el padre no tenga hijo derecho.
- Resultado: 50 30 20 40 35 70 60 65 80.

#### PostOrder (izquierda, derecha, nodo)

```cpp
static Node* first(Node* root) { return Base::deepest(root); }

static Node* next(Node* cur) {
    Node* p = cur->m_pParent;
    if (p && cur == p->m_pChild[L] && p->m_pChild[R])
        return Base::deepest(p->m_pChild[R]);
    return p;
}
```

- **Primero:** la hoja más profunda yendo siempre por el primer hijo (20).
- **Siguiente:**
  - Si `cur` es hijo izquierdo y el padre tiene hijo derecho → el `deepest` del subárbol derecho (de 20 → `deepest(40)` = 35).
  - Si no → el padre, porque ya terminó con sus dos subárboles.
- Resultado: 20 35 40 30 65 60 80 70 50.

### 5.5 Los 6 recorridos públicos

```cpp
template <TreeOrder Order, bool Reverse>
using Traversal = TreeTraversal<BinaryTreeIterator<const Node, Order, Reverse>>;

auto InOrder() const          { return traversal<TreeOrder::InOrder,   false>(); }
auto ReverseInOrder() const   { return traversal<TreeOrder::InOrder,   true>();  }
auto PreOrder() const         { return traversal<TreeOrder::PreOrder,  false>(); }
auto ReversePreOrder() const  { return traversal<TreeOrder::PostOrder, true>();  }
auto PostOrder() const        { return traversal<TreeOrder::PostOrder, false>(); }
auto ReversePostOrder() const { return traversal<TreeOrder::PreOrder,  true>();  }
```

**¿Por qué `ReversePreOrder` usa `PostOrder`?** El preorden es *nodo, izquierda, derecha*. Leído al revés es *derecha, izquierda, nodo*, que es justamente el **postorden del árbol espejo** (`Reverse = true` intercambia L y R). Lo mismo pasa con `ReversePostOrder` = preorden espejo. Así, 6 recorridos salen de 3 algoritmos sin necesidad de guardar nada en memoria.

`TreeTraversal` es un **rango** muy liviano que solo guarda la raíz:

```cpp
template <typename Iterator>
class TreeTraversal {
    typename Iterator::pointer m_root;
public:
    explicit TreeTraversal(typename Iterator::pointer root) : m_root(root) {}
    Iterator begin() const { return Iterator(m_root); }
    Iterator end() const { return Iterator(nullptr); }
};
```

Por eso se puede escribir:

```cpp
for (auto&& node : arbol.PreOrder())
    std::cout << node << ' ';
```

Además, `arbol.begin()`/`end()` (inorden) y `rbegin()`/`rend()` (inorden inverso) vienen de los traits. Con ellos funcionan `for (auto& n : arbol)`, `call`, `rcall`, `FirstThat`, `operator<<`, etc. Todo lo de `SearchTraversalOps` se apoya en estos iteradores.

### 5.6 Resumen de reutilización

| Pieza | La escribe | La reutilizan |
|---|---|---|
| `m_pChild[2]` + `bool` | `BinaryTreeNode` | insertar, rotar (2 en 1), recorridos inversos, `redistribute` (4 en 1) |
| `rotate` (punteros) | `BinaryTree` | `AVLTree::rotate` |
| insertar/borrar/buscar/copiar | `BinaryTree` | `AVLTree`, `HashTable` |
| hooks virtuales | `BinaryTree` (vacíos) | `AVLTree` (balanceo) |
| policies L/R | `TraversalBase` | 3 algoritmos → 6 recorridos |
| `GeneralIterator` | — | iteradores de Vector, listas y árbol |
