module instr_reg (
    input              clk,    // Clock signal for synchronization
    input              rst,    // Active-low synchronous reset
    input      [1:0]   fetch,  // Source select: 2'b01 = register path (ins_p1), 2'b10 = RAM/ROM path (ins_p2)
    input      [7:0]   data,   // Instruction data input
    output     [2:0]   ins,    // High 3 bits of the instruction (opcode)
    output     [4:0]   ad1,    // Low 5 bits of the instruction (register address)
    output     [7:0]   ad2     // Full 8-bit data from the second source
);

    reg [7:0] ins_p1;
    reg [7:0] ins_p2;

    always @(posedge clk) begin
        if (!rst) begin
            ins_p1 <= 8'b0;
            ins_p2 <= 8'b0;
        end else begin
            case (fetch)
                2'b01: ins_p1 <= data;
                2'b10: ins_p2 <= data;
                default: begin
                    ins_p1 <= ins_p1;
                    ins_p2 <= ins_p2;
                end
            endcase
        end
    end

    assign ins = ins_p1[7:5];
    assign ad1 = ins_p1[4:0];
    assign ad2 = ins_p2;

endmodule
