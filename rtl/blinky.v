module top (input wire clk25, output wire led_n);

reg [24:0] count = 0;

always @(posedge clk25)
    count <= count + 1'b1;

assign led_n = count[24]; // about 0.75 Hz

endmodule
