from paraview.simple import *

layout = GetLayout()
graph_view = GetActiveViewOrCreate('RenderView')

graph = LegacyVTKReader(registrationName='graph.vtk', FileNames=['graph.vtk'])
graph_display = Show(graph, graph_view)
graph_display.SetRepresentationType('Wireframe')
graph_display.LineWidth = 2
graph_display.PointSize = 6
graph_display.RenderPointsAsSpheres = 1
ColorBy(graph_display, ('POINTS', 'on_path'))
graph_display.SetScalarBarVisibility(graph_view, True)
ResetCamera(graph_view)

layout.SplitHorizontal(0, 0.5)
rtree_view = CreateView('RenderView')
AssignViewToLayout(view=rtree_view, layout=layout, hint=2)

rtree = LegacyVTKReader(registrationName='rtree.vtk', FileNames=['rtree.vtk'])
rtree_display = Show(rtree, rtree_view)
rtree_display.SetRepresentationType('Surface With Edges')
rtree_display.Opacity = 0.4
ColorBy(rtree_display, ('CELLS', 'level'))
rtree_display.SetScalarBarVisibility(rtree_view, True)
rtree_view.CameraPosition = [1, -1, 1]
ResetCamera(rtree_view)

Render(graph_view)
Render(rtree_view)
