import RailwayCore
let planned = RailAppearance(category: .construction, colors: [], isUrbanLifecycle:true)
let main = RailAppearance(category:.construction,colors:[])
let overview = planned.strokes(zoom:10), detail = planned.strokes(zoom:13)
precondition(overview.count==1 && overview[0].color.hex=="#899CA9" && overview[0].dash == [5,6])
precondition(detail.count==1 && detail[0].color.hex=="#899CA9" && detail[0].dash == [7,5])
precondition(overview[0].width < detail[0].width)
precondition(main.strokes(zoom:10)[0].color.hex=="#BB8B3B")
print("urban overview", overview[0].width, "urban detail", detail[0].width, "heavy rail", main.strokes(zoom:10)[0].color.hex)
