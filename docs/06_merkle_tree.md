# Merkle Tree reutilizando `BinaryTreeNode`, iteradores y mixins

Archivos que se reutilizan: `containers/core/GeneralNode.h`, `containers/trees/binarytree.h`, `containers/trees/binarytreeiterator.h`, `containers/core/traversalops.h`, `containers/core/visualization.h`, `containers/core/traits.h`.

Archivo: `containers/trees/merkletree.h`.

> **Estado actual:** `MerkleTree` ya está implementado y **hereda de `BinaryTreeBase`**, la clase base sin comparación que se extrajo de `BinaryTree` (ver §4.5). `is_leaf()` vive ahora en `BinaryTreeNode`, y `m_leaves`, `ProofStep`/`Proof` y la construcción usan el `Vector` del proyecto en lugar de `std::vector`.

Este documento explica qué es un Merkle Tree, qué tiene de nuevo frente a los árboles que ya existen en el proyecto (`BinaryTree`, `AVLTree`, `HashTable`) y cómo implementarlo **reusando** los nodos, los iteradores sin pila, los mixins de recorrido y el dibujo en consola.

---

## 1. ¿Qué es un Merkle Tree?

Es un árbol binario donde **cada nodo guarda un hash**:

- Las **hojas** guardan el hash de un bloque de datos: `H(dato)`.
- Cada **nodo interno** guarda el hash de la concatenación de los hashes de sus dos hijos: `H(izq || der)`.
- La **raíz** (Merkle root) es un único valor que **resume todos los datos**.

```
                     root = H(H12 || H34)
                    /                    \
          H12 = H(H1 || H2)         H34 = H(H3 || H4)
           /          \              /          \
     H1 = H(A)   H2 = H(B)     H3 = H(C)   H4 = H(D)
         |           |             |           |
         A           B             C           D        ← datos
```

Si alguien cambia un solo byte de `C`, cambia `H3`, eso cambia `H34` y eso cambia la raíz. Basta comparar **una sola raíz** para saber si dos conjuntos de datos son idénticos.

Se usa en Git (los objetos `tree` y `commit` forman un DAG de Merkle), Bitcoin/Ethereum (raíz de transacciones en cada bloque), IPFS, BitTorrent, Certificate Transparency (RFC 6962), Cassandra/DynamoDB (anti-entropy entre réplicas) y ZFS/Btrfs (checksums de bloques).

---

## 2. ¿Qué lo hace novedoso?

Los árboles del proyecto sirven para **encontrar** cosas rápido. El Merkle Tree sirve para **demostrar** cosas rápido.

| Capacidad | Qué permite |
|---|---|
| **Detección de alteraciones** | Un cambio en cualquier hoja cambia la raíz. La raíz es una "huella" de todo el conjunto. |
| **Prueba de inclusión en O(log n)** | Para demostrar que `C` está en el conjunto basta mandar `H4` y `H12` (los **hermanos** en el camino a la raíz). Con 1 millón de hojas son unos 20 hashes, no 1 millón de datos. |
| **Verificación sin tener los datos** | Quien verifica solo necesita conocer la raíz. No guarda el árbol. |
| **Sincronización eficiente** | Dos réplicas comparan raíces; si difieren, bajan solo por los subárboles cuyos hashes difieren hasta encontrar las hojas distintas. |
| **Actualización en O(log n)** | Cambiar una hoja solo obliga a recalcular los hashes de su camino a la raíz. |

Lo novedoso es que la **estructura del árbol es la prueba**: el camino de una hoja a la raíz es un certificado criptográfico de que esa hoja pertenece al conjunto.

---

## 3. Similitudes y diferencias con lo que ya existe

### 3.1 Lo que tiene en común (y por eso se puede reutilizar)

| Aspecto | `BinaryTree` / `AVLTree` | `MerkleTree` |
|---|---|---|
| Forma | Árbol binario | Árbol binario |
| Enlaces | `m_pChild[2]`, `m_pParent` | Los mismos |
| Lo que guarda cada nodo | `GeneralNode<T>`: `(valor, ref)` | `GeneralNode<Digest>`: `(hash, ref)` |
| Recorridos | `BinaryTreeIterator` en 6 órdenes sin pila | Los mismos (PostOrder es justo el orden para recalcular hashes) |
| Subir de un nodo a la raíz | `AVLTree::after_insert` sube por `m_pParent` corrigiendo `m_balance` | `update` sube por `m_pParent` recalculando hashes |
| Altura | AVL: O(log n) por rebalanceo | O(log n) por construcción (siempre casi completo) |
| Dibujo | `tree_view()` + `VisualOp` | El mismo `View` (heredado de `BinaryTreeBase`) |
| Concurrencia | `LockableOp::m_mutex` | El mismo |
| Recorrido genérico | `call`, `FirstThat` | Los mismos |

### 3.2 Lo que lo hace diferente

| Aspecto | `BinaryTree` / `AVLTree` | `MerkleTree` |
|---|---|---|
| ¿Dónde están los datos? | En **todos** los nodos | Solo en las **hojas** (internos = hashes derivados) |
| ¿Qué decide la posición? | El **valor** (`Compare`, `<`) | La **posición** del dato en la secuencia (índice) |
| ¿Necesita `Compare`? | Sí | **No** |
| Inserción | Baja comparando, agrega una hoja, rebalancea con rotaciones | Se construye **de abajo hacia arriba** por parejas; **no hay rotaciones** (rotar cambiaría la raíz) |
| Búsqueda por valor | O(log n) | No tiene sentido (no está ordenado). Se accede por **índice** de hoja |
| Valor de los nodos internos | Independiente | **Función** de los hijos: `H(izq || der)` |
| Operación estrella | `find`, `insert`, `remove` | `root_hash`, `proof`, `verify`, `update` |

### 3.3 Contraste con la `HashTable` del proyecto

La `HashTable` de `03_hashtable.md` se llama así pero **no usa función hash**: es un AVL ordenado por clave. El Merkle Tree es lo contrario: **no ordena nada** y **sí** depende totalmente de una función hash. Usan la función hash para cosas distintas:

| | Tabla hash clásica | Merkle Tree |
|---|---|---|
| Para qué usa el hash | Elegir una cubeta (dispersar) | Resumir e **identificar** contenido |
| Colisiones | Se toleran y se resuelven | Deben ser **inviables** (hash criptográfico) |
| Tamaño del hash | Pequeño, rápido | Grande (SHA-256: 32 bytes) |

---

## 4. Diseño propuesto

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
    class MerkleNode~Digest~
    class BinaryTreeBase~Traits, Ops~ {
        Node* m_root
        size()* 
        clear()
        height()
        tree_view()
        begin() / InOrder() / PreOrder() ...
    }
    class MerkleTraits~T, Hasher~ {
        value_type = T
        Digest
        Node = MerkleNode~Digest~
        ForwardIterator
        BackwardIterator
    }
    class MerkleTree~Traits, Ops~ {
        Vector~Node*~ m_leaves
        build()
        update(i, dato)
        root_hash()
        proof(i)
        verify(dato, prueba, raiz)$
    }
    class TraversalOps~...~ {
        LockableOp, CallOp, FirstThatOp, PrintableOp, VisualOp
    }
    GeneralNode <|-- BinaryTreeNode
    BinaryTreeNode <|-- MerkleNode
    TraversalOps <|-- BinaryTreeBase
    BinaryTreeBase <|-- MerkleTree
    BinaryTreeBase <|-- BinaryTree
    MerkleTree ..> MerkleTraits
    MerkleTree ..> BinaryTreeIterator
```

Las piezas son las mismas que usa el AVL: **nodo derivado + traits + clase contenedora + mixins**.

### 4.1 La idea clave: el `value_type` del nodo es el hash

`GeneralNode<T>` ya guarda `(m_value, m_ref)`. Para el Merkle Tree:

- `m_value` = el **hash** (`Digest`).
- `m_ref` = el **índice** de la hoja en la secuencia original (para internos, `-1`).

Así **no hay que tocar** `GeneralNode` ni `BinaryTreeNode`, y el `operator<<` existente ya imprime cada nodo como `(hash,ref)`.

### 4.2 El hasher (política, como `Compare` en los otros traits)

```cpp
#include <cstddef>
#include <functional>

template <typename T>
struct StdMerkleHasher {
    using Digest = std::size_t;

    static Digest mix(Digest seed, Digest v) {
        return seed ^ (v + 0x9e3779b97f4a7c15ULL + (seed << 6) + (seed >> 2));
    }

    static Digest leaf(const T& data) { return mix(0x00, std::hash<T>{}(data)); }
    static Digest combine(Digest left, Digest right) { return mix(mix(0x01, left), right); }
};
```

- `leaf` y `combine` usan **prefijos distintos** (`0x00` para hojas, `0x01` para internos), como pide RFC 6962. Sin eso, un atacante podría hacer pasar un nodo interno por una hoja (*second preimage attack*).
- `std::hash` **no es criptográfico**: sirve para la clase y para detectar cambios accidentales. Para seguridad real se cambia el hasher por uno que use SHA-256 (`Digest = std::array<unsigned char, 32>`). Como es una política del traits, el árbol no cambia.

### 4.3 El nodo

```cpp
#include "binarytree.h"

template <typename Digest>
class MerkleNode : public BinaryTreeNode<Digest, MerkleNode<Digest>> {
public:
    using Parent = BinaryTreeNode<Digest, MerkleNode<Digest>>;
    using Parent::Parent;
};
```

`is_leaf()` ya no se define aquí: se movió a `BinaryTreeNode` porque es una propiedad de cualquier nodo binario. Es exactamente el mismo truco que `AVLNode`: CRTP con `NodeSelf` para que `m_pChild` y `m_pParent` sean punteros a `MerkleNode` y no a `BinaryTreeNode`. Se hereda `getValue()`, `value()`, `getRef()` y el `operator<<`.

Comparación directa:

```cpp
template <typename T> class AVLNode : public BinaryTreeNode<T, AVLNode<T>> {
    int m_balance = 0;
};

template <typename Digest> class MerkleNode : public BinaryTreeNode<Digest, MerkleNode<Digest>> {};
```

### 4.4 El traits

Va en `traits.h`, junto a `BinaryTreeTraits` y `AVLTraits`:

```cpp
template <typename Digest> class MerkleNode;
template <typename T> struct StdMerkleHasher;

template <typename T, typename HasherType = StdMerkleHasher<T>>
struct MerkleTraits {
    using value_type = T;
    using Hasher = HasherType;
    using Digest = typename Hasher::Digest;
    using Node = MerkleNode<Digest>;
    using ForwardIterator = BinaryTreeIterator<const Node, TreeOrder::PostOrder>;
    using BackwardIterator = BinaryTreeIterator<const Node, TreeOrder::PostOrder, true>;
};
```

Diferencias con `BinaryTreeTraits`:

- No hay `Compare`: el Merkle Tree no ordena.
- Se agrega `Hasher` y `Digest`.
- El recorrido por defecto es **PostOrder** (hijos antes que el padre), que es el orden natural en que se calculan los hashes: cuando se visita un nodo, sus dos hijos ya están listos.

### 4.5 ¿Heredar de `BinaryTree` o no? Se extrajo `BinaryTreeBase`

| Opción | Ventaja | Problema |
|---|---|---|
| **A. `MerkleTree : BinaryTree`** | Hereda todo | `insert` es de BST y exige `Compare`; `remove` y la rotación romperían los hashes. Violaría Liskov. |
| **B. Clase propia que repite lo común** | Sin arrastrar la semántica de BST | Duplica `m_root`, `clear`, copia, `View`, `height`, iteradores y los 6 recorridos |
| **C. Extraer `BinaryTreeBase` (implementada)** | `BinaryTree` y `MerkleTree` comparten lo común y cada uno agrega lo suyo | Un refactor de `binarytree.h` |

Se implementó **C**. `BinaryTreeBase<Traits, Ops>` hereda de los mixins (`Ops`) y contiene todo lo que **no depende de comparar**:

| En `BinaryTreeBase` | Se queda en `BinaryTree` |
|---|---|
| `m_root` (ahora `protected`) | `m_size`, `m_comp` |
| Copia profunda de la estructura (`clone`) y destructor | `insert`, `insert_unique`, `remove`, `find`, `contains`, `operator[]` |
| `clear()`, `empty()`, `height()` | `after_insert`, `after_remove`, `replacement`, `take_place` (ganchos del AVL) |
| `View` y `tree_view()` | `swap`, asignación |
| `begin/end/rbegin/rend` y los 6 recorridos (`InOrder`, `ReverseInOrder`, ...) | `size()` (cuenta propia) |
| `reset()` y `print_node()` virtuales | `reset()` que además pone `m_size = 0` |

Dos detalles del diseño:

- `size()` es **virtual puro** en la base: `BinaryTree` devuelve `m_size`; `MerkleTree` devuelve `m_leaves.size()`. Con eso `empty()` también vive en la base.
- `reset()` es el gancho de `clear()`: la base destruye el árbol y cada derivada limpia su estado extra (`m_size = 0` en `BinaryTree`, `m_leaves.clear()` en `MerkleTree`). Así `clear()` se escribe una sola vez.

`BinaryTreeBase` no tiene `insert` ni `Compare`, así que un `MerkleTree` **no puede** usarse donde se espera un `BinaryTree` (no hay Liskov roto), pero sí donde solo se necesita "un árbol binario recorrible y dibujable".

`side_of`, `destroy` y `clone` siguen siendo funciones libres compartidas (`side_of` se usa en `proof`).

### 4.6 Los mixins

`MerkleTree` hereda de los mismos `TraversalOps`, pero se arma una combinación propia **sin** `ReadableOp` ni `ApplyFunctionOp`:

```cpp
using MerkleTraversalOps = TraversalOps<CallOp, RCallOp, FirstThatOp, RFirstThatOp,
                                        PrintableOp, VisualOp>;
```

- **Sin `ApplyFunctionOp`**: modificar `value()` desde afuera rompería el invariante `padre = H(izq || der)`.
- **Sin `ReadableOp`**: `<<` imprime nodos `(hash,ref)` pero `>>` leería `(dato,ref)`. No es simétrico, así que mejor no ofrecer `>>`.
- **Con `PrintableOp`, `VisualOp`, `CallOp`, `FirstThatOp`**: funcionan tal cual porque solo necesitan `begin()`, `end()`, `rbegin()`, `rend()`, `tree_view()` y `m_mutex`.

Esto muestra la ventaja de los mixins: cada contenedor elige qué operaciones tienen sentido.

---

## 5. Implementación

Resumen del archivo real (`containers/trees/merkletree.h`), sin el `StdMerkleHasher` ni los `#include`:

```cpp
template <typename Digest>
class MerkleNode : public BinaryTreeNode<Digest, MerkleNode<Digest>> {
public:
  using Parent = BinaryTreeNode<Digest, MerkleNode<Digest>>;
  using Parent::Parent;
};

using MerkleTraversalOps = TraversalOps<CallOp, RCallOp, FirstThatOp,
                                        RFirstThatOp, PrintableOp, VisualOp>;

template <typename Traits, typename Ops = MerkleTraversalOps>
class MerkleTree : public BinaryTreeBase<Traits, Ops> {
public:
  using Base = BinaryTreeBase<Traits, Ops>;
  using value_type = typename Traits::value_type;
  using Hasher = typename Traits::Hasher;
  using Digest = typename Traits::Digest;
  using Node = typename Traits::Node;
  using NodePtr = Node *;

  struct ProofStep {
    Digest sibling{};
    bool sibling_is_right = false;
  };
  using Proof = Vector<VectorTraits<ProofStep>>;

private:
  using Level = Vector<VectorTraits<NodePtr>>;

  Level m_leaves;

  static void discard(Level &level, std::size_t from = 0) {
    for (std::size_t i = from; i < level.size(); ++i)
      destroy(level.at(i).getValue());
  }

  void build() {
    Level level = m_leaves;
    while (level.size() > 1) {
      Level next;
      std::size_t i = 0;
      try {
        for (; i + 1 < level.size(); i += 2) {
          NodePtr left = level.at(i).getValue();
          NodePtr right = level.at(i + 1).getValue();
          NodePtr parent = new Node(
              Hasher::combine(left->getValue(), right->getValue()), Ref(-1));
          parent->m_pChild[0] = left;
          parent->m_pChild[1] = right;
          try {
            next.push_back(parent, Ref(next.size()));
          } catch (...) {
            parent->m_pChild[0] = parent->m_pChild[1] = nullptr;
            delete parent;
            throw;
          }
          left->m_pParent = right->m_pParent = parent;
        }
        if (i < level.size())
          next.push_back(level.at(i).getValue(), Ref(next.size()));
      } catch (...) {
        discard(next);
        discard(level, i);
        m_leaves.clear();
        throw;
      }
      level.swap(next);
    }
    this->m_root = level.empty() ? nullptr : level.at(0).getValue();
  }

  void collect_leaves() {
    m_leaves.clear();
    using Leaves = TreeTraversal<BinaryTreeIterator<Node, TreeOrder::InOrder>>;
    for (auto &node : Leaves(this->m_root))
      if (node.is_leaf())
        m_leaves.push_back(&node, Ref(m_leaves.size()));
  }

protected:
  void reset() override {
    Base::reset();
    m_leaves.clear();
  }

public:
  MerkleTree() = default;

  template <std::input_iterator It>
  MerkleTree(It first, It last) {
    try {
      for (; first != last; ++first) {
        Ref index = Ref(m_leaves.size());
        m_leaves.push_back(new Node(Hasher::leaf(*first), index), index);
      }
    } catch (...) {
      discard(m_leaves);
      throw;
    }
    build();
  }

  MerkleTree(std::initializer_list<value_type> blocks)
      : MerkleTree(blocks.begin(), blocks.end()) {}

  MerkleTree(const MerkleTree &other) : Base(other) { collect_leaves(); }

  MerkleTree(MerkleTree &&other) noexcept { swap(other); }

  MerkleTree &operator=(MerkleTree other) noexcept {
    swap(other);
    return *this;
  }

  void swap(MerkleTree &other) noexcept {
    if (this == &other)
      return;
    std::scoped_lock lock(this->m_mutex, other.m_mutex);
    std::swap(this->m_root, other.m_root);
    m_leaves.swap(other.m_leaves);
  }

  std::size_t size() const override { return m_leaves.size(); }

  Digest root_hash() const {
    std::lock_guard lock(this->m_mutex);
    if (!this->m_root)
      throw std::logic_error("MerkleTree vacio");
    return this->m_root->getValue();
  }

  void update(std::size_t index, const value_type &block) {
    std::lock_guard lock(this->m_mutex);
    NodePtr node = m_leaves.at(index).getValue();
    node->value() = Hasher::leaf(block);
    for (NodePtr p = node->m_pParent; p; p = p->m_pParent)
      p->value() = Hasher::combine(p->m_pChild[0]->getValue(),
                                   p->m_pChild[1]->getValue());
  }

  Proof proof(std::size_t index) const {
    std::lock_guard lock(this->m_mutex);
    Proof steps;
    const Node *node = m_leaves.at(index).getValue();
    for (; node->m_pParent; node = node->m_pParent) {
      bool side = side_of(node);
      steps.push_back({node->m_pParent->m_pChild[!side]->getValue(), !side},
                      Ref(steps.size()));
    }
    return steps;
  }

  static bool verify(const value_type &block, const Proof &steps,
                     const Digest &root) {
    Digest hash = Hasher::leaf(block);
    for (const auto &step : steps) {
      const ProofStep &s = step.getValue();
      hash = s.sibling_is_right ? Hasher::combine(hash, s.sibling)
                                : Hasher::combine(s.sibling, hash);
    }
    return hash == root;
  }
};

template <typename T, typename Hasher = StdMerkleHasher<T>>
using MerkleOf = MerkleTree<MerkleTreeTraits<T, Hasher>>;

#endif // !__MERKLETREE_H__
```

### 5.1 Qué hace cada parte y de dónde viene

| Parte | Qué hace | Qué reutiliza |
|---|---|---|
| `build()` | Arma el árbol por niveles, de abajo hacia arriba, emparejando nodos de a dos | `Node(valor, ref)` de `GeneralNode`, `m_pChild`, `m_pParent` |
| Hoja impar | Se **promueve** sin pareja al siguiente nivel | — (ver 6.1) |
| `update(i, dato)` | Cambia la hoja `i` y sube recalculando hashes | Mismo patrón que `AVLTree::after_insert`: `for (; node; node = node->m_pParent)` |
| `proof(i)` | Sube desde la hoja guardando el hash del **hermano** y de qué lado está | `side_of`, `m_pParent`, `m_pChild[!side]` (igual que `BinaryTree::unlink`) |
| `verify(...)` | Recalcula la raíz con el dato y la prueba. Es `static`: no necesita el árbol | — |
| `View`, `tree_view()` | Expone el árbol a `visual::print_tree` | Heredado de `BinaryTreeBase` (cumple el concept `TreeView`) |
| `begin/end`, `InOrder()`... | Recorridos sin pila | Heredados de `BinaryTreeBase` |
| `size()`, `reset()` | `size()` es `m_leaves.size()`; `reset()` limpia además `m_leaves` | Ganchos virtuales de `BinaryTreeBase` (`clear()`, `empty()`, destructor y copia vienen de la base) |
| `collect_leaves()` | Tras copiar, reconstruye el índice de hojas | `TreeTraversal` + `InOrder` (las hojas salen de izquierda a derecha) |
| `m_mutex`, `call`, `<<`, `print_tree` | Concurrencia, recorrido genérico, impresión, dibujo | `LockableOp`, `CallOp`, `PrintableOp`, `VisualOp` (vía `Ops` de la base) |

### 5.2 Por qué `m_leaves`

En un BST se llega a un nodo **comparando**. En un Merkle Tree no hay orden por valor, así que se llega a una hoja por **índice**. `m_leaves[i]` da la hoja `i` en O(1) y desde ahí se sube por `m_pParent`. Por eso hacía falta que `BinaryTreeNode` ya tuviera puntero al padre: sin él, `update` y `proof` tendrían que bajar desde la raíz.

Se usa el `Vector` del proyecto (`Vector<VectorTraits<NodePtr>>`), no `std::vector`.

---

## 6. Detalles finos

### 6.1 Número impar de hojas

Hay dos convenciones:

| Convención | Quién la usa | Problema |
|---|---|---|
| **Duplicar** el último: `H(x || x)` | Bitcoin | Las listas `[A,B,C]` y `[A,B,C,C]` dan la **misma raíz** (CVE-2012-2459) |
| **Promover** el nodo sin pareja | RFC 6962, este diseño | Ninguno; el árbol queda casi completo |

Con promoción, todo nodo interno tiene **exactamente dos hijos**, lo que simplifica `update` (no hay que revisar `nullptr`).

```
5 hojas:            root
                  /      \
               H1234      H5      ← H5 sube sin pareja
              /    \
           H12      H34
          /  \     /   \
         H1  H2   H3   H4
```

### 6.2 Por qué no hay rotaciones

En el AVL, rotar no cambia **qué** hay en el árbol, solo **dónde**, y el recorrido InOrder sigue igual. En un Merkle Tree rotar cambia qué hijos tiene cada padre, y por lo tanto **cambia la raíz**. El balance no se mantiene con rotaciones: se obtiene gratis porque `build()` arma el árbol por niveles.

### 6.3 Agregar hojas

`push_back(dato)` puede hacerse de dos formas:

- **Simple**: agregar a `m_leaves` y volver a llamar a `build()` (O(n)).
- **Incremental** (lo que hace Certificate Transparency y lo que hace hoy el código): tratar los subárboles completos por tamaño como un contador binario y rehacer solo la columna derecha. O(log n).

### 6.4 Complejidades

| Operación | Costo |
|---|---|
| Construir con n hojas | O(n) (n−1 nodos internos) |
| `root_hash()` | O(1) |
| `update(i, dato)` | O(log n) |
| `proof(i)` | O(log n) tiempo y tamaño |
| `verify(...)` | O(log n), sin el árbol |
| Memoria | 2n − 1 nodos |

---

## 7. Uso esperado

```cpp
#include "containers/trees/merkletree.h"
#include <iostream>
#include <string>

void DemoMerkleTree() {
    MerkleOf<std::string> tree{"A", "B", "C", "D", "E"};

    tree.print_tree(std::cout);
    std::cout << tree << '\n';

    auto root = tree.root_hash();
    auto proof = tree.proof(2);

    std::cout << MerkleOf<std::string>::verify("C", proof, root) << '\n';
    std::cout << MerkleOf<std::string>::verify("X", proof, root) << '\n';

    tree.update(2, "X");
    std::cout << (tree.root_hash() != root) << '\n';
}
```

Los demos reales son `./main merkle-base` (recorridos, pruebas, `update`, copia/`clear` y carrera de hilos), `./main merkle-bitcoin` (SHA-256 doble contra el bloque 170) y `./main merkle-steps` (construcción, `update` y verificación de una prueba hash a hash). En `Demos.cpp` el apoyo son **funciones sueltas** (`ShortHash`, `ShowMerkle`, `PrintMerkleNode`, `TestMerkle*`), no clases: la visualización paso a paso solo recorre `m_pChild` recursivamente e imprime `bloque:hash` en cada hoja.

Salida esperada (los números de hash dependen de la implementación de `std::hash`):

```
1     ← "C" está en la posición 2
0     ← "X" no coincide con la raíz
1     ← al cambiar una hoja, cambió la raíz
```

---

## 7.1 `push_back`/`append` y modo Bitcoin

**`push_back(bloque)` / `append(bloque)`**: agrega una hoja al final. Es incremental: calcula los "picos" (subárboles perfectos según los bits de `n`), rehace solo los nodos que los unen y libera los viejos. Cuesta O(log n) hashes. Si algo lanza una excepción, el árbol queda como estaba.

**Nodo impar.** Se elige con una constante del hasher: `static constexpr bool duplicate_odd = true;`. Sin ella (`StdMerkleHasher`, `Sha256MerkleHasher`) el nodo suelto **sube tal cual**. Con ella, el nodo suelto tiene un padre de **un solo hijo** (`m_pChild[1] == nullptr`) cuyo hash es `combine(h, h)`; no se copia el nodo. `update` y `proof` tratan el hijo faltante como el mismo nodo (`second_hash`).

**`BitcoinMerkleHasher`** (`sha256.h`): las hojas son txids ya hasheados (`leaf` es la identidad), `combine` es SHA-256 doble de `izq || der` y `duplicate_odd = true`. `Sha256Digest::from_display_hex` / `display_hex` convierten al orden invertido en que Bitcoin muestra los hashes.

```cpp
using Btc = MerkleOf<Sha256Digest, BitcoinMerkleHasher>;
Btc b170{Sha256Digest::from_display_hex("b1fea5...5082"), Sha256Digest::from_display_hex("f4184f...9e16")};
b170.root_hash().display_hex();   // 7dac2c5666815c17a3b36427de37bb9d2e2c5ccec3f8633eb91a4205cb4c10ff
```

Esa raíz es la real del bloque 170 de Bitcoin, y `DemoMerkleBitcoin` (`./main merkle-bitcoin`) la comprueba. También comprueba que `{a,b,c}` y `{a,b,c,c}` dan la misma raíz (la conocida debilidad CVE-2012-2459). Se difiere de Bitcoin real en que **no hay prefijos de hoja/nodo** en este modo, justamente para que coincida.

---

## 8. Resumen

- Un Merkle Tree es un **árbol binario de hashes**: las hojas resumen los datos y la raíz resume todo el conjunto.
- Lo nuevo: **demuestra** pertenencia e integridad con O(log n) hashes, sin tener los datos.
- Se parece a lo que ya hay: es un árbol binario con `m_pChild[2]` y `m_pParent`, se recorre con los mismos iteradores, se dibuja con el mismo `View` y usa los mismos mixins.
- Se diferencia en que **no ordena** (no hay `Compare`), los datos van **solo en las hojas**, se construye **de abajo hacia arriba** y **no rota**.
- Reutiliza: `GeneralNode` (con `Digest` como valor y `Ref` como índice), `BinaryTreeNode` vía CRTP (como `AVLNode`), `BinaryTreeIterator`/`TreeTraversal`, `LockableOp`, `CallOp`, `PrintableOp`, `VisualOp` y el patrón de subir por `m_pParent` del AVL.
- No hereda de `BinaryTree` (no es un árbol de búsqueda) sino de `BinaryTreeBase`, la parte de `BinaryTree` que no depende de `Compare`: raíz, copia, `clear`, `height`, `View`, iteradores y los 6 recorridos.
