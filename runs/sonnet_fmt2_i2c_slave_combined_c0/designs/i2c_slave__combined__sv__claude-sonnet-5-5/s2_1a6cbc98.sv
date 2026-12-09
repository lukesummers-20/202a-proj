module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IGN    = 3'd0,
        S_ADDR   = 3'd1,
        S_PTR    = 3'd2,
        S_WDATA  = 3'd3,
        S_RFIRST = 3'd4,
        S_RDATA  = 3'd5
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] ptr;

    logic [7:0] rd_data;
    always_comb begin
        rd_data = 8'h00;
        case (ptr)
            8'd0: rd_data = reg0_o;
            8'd1: rd_data = reg1_o;
            8'd2: rd_data = reg2_o;
            8'd3: rd_data = reg3_o;
            8'd4: rd_data = reg4_i;
            8'd5: rd_data = reg5_i;
            8'd6: rd_data = reg6_i;
            8'd7: rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= S_IGN;
            cnt    <= 4'd0;
            shift  <= 8'h00;
            sda_o  <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGN;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (cnt < 4'd8) begin
                    cnt <= cnt + 4'd1;
                    if (state == S_ADDR || state == S_PTR || state == S_WDATA)
                        shift <= {shift[6:0], sda_f};
                end else begin
                    if (cnt == 4'd8) begin
                        if (state == S_RDATA && sda_f)
                            state <= S_IGN;
                    end
                    cnt <= 4'd9;
                end
            end else if (scl_fall) begin
                if (cnt == 4'd9) begin
                    cnt <= 4'd0;
                    if (state == S_RFIRST || state == S_RDATA) begin
                        state <= S_RDATA;
                        shift <= rd_data;
                        sda_o <= rd_data[7];
                        ptr   <= ptr + 8'd1;
                    end else begin
                        sda_o <= 1'b1;
                    end
                end else if (cnt == 4'd8) begin
                    case (state)
                        S_ADDR: begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= shift[0] ? S_RFIRST : S_PTR;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end
                        S_PTR: begin
                            ptr   <= shift;
                            sda_o <= 1'b0;
                            state <= S_WDATA;
                        end
                        S_WDATA: begin
                            sda_o <= 1'b0;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= shift;
                                8'd1: reg1_o <= shift;
                                8'd2: reg2_o <= shift;
                                8'd3: reg3_o <= shift;
                                default: ;
                            endcase
                        end
                        S_RDATA: begin
                            sda_o <= 1'b1;
                        end
                        default: sda_o <= 1'b1;
                    endcase
                end else if (cnt != 4'd0 && state == S_RDATA) begin
                    shift <= {shift[6:0], 1'b0};
                    sda_o <= shift[6];
                end
            end
        end
    end

endmodule
