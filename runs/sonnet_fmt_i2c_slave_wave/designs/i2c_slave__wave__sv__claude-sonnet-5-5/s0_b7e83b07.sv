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
        S_IDLE = 3'd0,
        S_ADDR = 3'd1,
        S_PTR  = 3'd2,
        S_WR   = 3'd3,
        S_RD   = 3'd4
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_c, sda_c;

    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       cont;

    logic scl_rise, scl_fall, start_c, stop_c;
    logic [7:0] rdbyte;

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = ~sda_f & sda_p & scl_f;
    assign stop_c   = sda_f & ~sda_p & scl_f;

    always_comb begin
        case (ptr)
            8'd0: rdbyte = reg0_o;
            8'd1: rdbyte = reg1_o;
            8'd2: rdbyte = reg2_o;
            8'd3: rdbyte = reg3_o;
            8'd4: rdbyte = reg4_i;
            8'd5: rdbyte = reg5_i;
            8'd6: rdbyte = reg6_i;
            8'd7: rdbyte = reg7_i;
            default: rdbyte = 8'h00;
        endcase
    end

    // input conditioning
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; scl_f <= 1'b1; scl_p <= 1'b1; scl_c <= 3'd0;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1; sda_f <= 1'b1; sda_p <= 1'b1; sda_c <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;
            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end
        end
    end

    // protocol logic
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            cnt    <= 4'd0;
            sh     <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            cont   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (cnt < 4'd8) begin
                    sh  <= {sh[6:0], sda_f};
                    cnt <= cnt + 4'd1;
                end else if (cnt == 4'd8) begin
                    cnt <= 4'd9;
                    if (state == S_RD)
                        cont <= ~sda_f;
                end
            end else if (scl_fall) begin
                if (cnt == 4'd8) begin
                    case (state)
                        S_ADDR: begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                cont  <= 1'b1;
                                state <= sh[0] ? S_RD : S_PTR;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                        S_PTR: begin
                            ptr   <= sh;
                            sda_o <= 1'b0;
                            state <= S_WR;
                        end
                        S_WR: begin
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                        end
                        S_RD: begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                        end
                        default: ;
                    endcase
                end else if (cnt == 4'd9) begin
                    cnt <= 4'd0;
                    if (state == S_RD) begin
                        if (cont) begin
                            tx    <= rdbyte;
                            sda_o <= rdbyte[7];
                        end else begin
                            state <= S_IDLE;
                            sda_o <= 1'b1;
                        end
                    end else begin
                        sda_o <= 1'b1;
                    end
                end else if (state == S_RD && cnt >= 4'd1 && cnt <= 4'd7) begin
                    sda_o <= tx[6];
                    tx    <= {tx[6:0], 1'b0};
                end
            end
        end
    end

endmodule
