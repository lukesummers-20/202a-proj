module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic in_raw,
    output logic out_q
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1    <= 1'b1;
            s2    <= 1'b1;
            cnt   <= 3'd0;
            out_q <= 1'b1;
        end else begin
            s1 <= in_raw;
            s2 <= s1;
            if (s2 == out_q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                out_q <= s2;
                cnt   <= 3'd0;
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
        S_IDLE,
        S_ADDR,
        S_PTR,
        S_WDATA,
        S_RDATA
    } state_t;

    state_t     state;
    logic [3:0] n;       // rising edges processed in current byte (0..8)
    logic [7:0] sh;      // receive shift register
    logic [7:0] tx;      // transmit shift register
    logic [7:0] ptr;     // register pointer
    logic [7:0] r0, r1, r2, r3;
    logic       sda_r;

    logic scl_q, sda_q;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall;
    logic start_ev, stop_ev;

    i2c_filt u_filt_scl (.clk(clk), .rst(rst), .in_raw(scl),   .out_q(scl_q));
    i2c_filt u_filt_sda (.clk(clk), .rst(rst), .in_raw(sda_i), .out_q(sda_q));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_q;
            sda_p <= sda_q;
        end
    end

    always_comb begin
        scl_rise = scl_q & ~scl_p;
        scl_fall = ~scl_q & scl_p;
        start_ev = scl_q & ~sda_q & sda_p;
        stop_ev  = scl_q & sda_q & ~sda_p;
    end

    function automatic logic [7:0] rd_val(
        input logic [7:0] a,
        input logic [7:0] v0, input logic [7:0] v1,
        input logic [7:0] v2, input logic [7:0] v3,
        input logic [7:0] v4, input logic [7:0] v5,
        input logic [7:0] v6, input logic [7:0] v7
    );
        case (a)
            8'd0:    rd_val = v0;
            8'd1:    rd_val = v1;
            8'd2:    rd_val = v2;
            8'd3:    rd_val = v3;
            8'd4:    rd_val = v4;
            8'd5:    rd_val = v5;
            8'd6:    rd_val = v6;
            8'd7:    rd_val = v7;
            default: rd_val = 8'h00;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            n     <= 4'd0;
            sh    <= 8'h00;
            tx    <= 8'h00;
            ptr   <= 8'h00;
            r0    <= 8'h00;
            r1    <= 8'h00;
            r2    <= 8'h00;
            r3    <= 8'h00;
            sda_r <= 1'b1;
        end else if (start_ev) begin
            state <= S_ADDR;
            n     <= 4'd0;
            sh    <= 8'h00;
            sda_r <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            n     <= 4'd0;
            sda_r <= 1'b1;
        end else if (scl_fall) begin
            case (state)
                S_ADDR: begin
                    if (n == 4'd8)
                        sda_r <= (sh[7:1] == 7'h3C) ? 1'b0 : 1'b1;
                    else
                        sda_r <= 1'b1;
                end
                S_PTR,
                S_WDATA: begin
                    sda_r <= (n == 4'd8) ? 1'b0 : 1'b1;
                end
                S_RDATA: begin
                    if (n == 4'd8)
                        sda_r <= 1'b1;
                    else
                        sda_r <= tx[7];
                end
                default: sda_r <= 1'b1;
            endcase
        end else if (scl_rise) begin
            case (state)
                S_ADDR: begin
                    if (n < 4'd8) begin
                        sh <= {sh[6:0], sda_q};
                        n  <= n + 4'd1;
                    end else begin
                        n <= 4'd0;
                        if (sh[7:1] == 7'h3C) begin
                            if (sh[0]) begin
                                state <= S_RDATA;
                                tx    <= rd_val(ptr, r0, r1, r2, r3,
                                                reg4_i, reg5_i, reg6_i, reg7_i);
                            end else begin
                                state <= S_PTR;
                            end
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end
                S_PTR: begin
                    if (n < 4'd8) begin
                        sh <= {sh[6:0], sda_q};
                        n  <= n + 4'd1;
                    end else begin
                        n     <= 4'd0;
                        ptr   <= sh;
                        state <= S_WDATA;
                    end
                end
                S_WDATA: begin
                    if (n < 4'd8) begin
                        sh <= {sh[6:0], sda_q};
                        n  <= n + 4'd1;
                    end else begin
                        n   <= 4'd0;
                        ptr <= ptr + 8'd1;
                        case (ptr)
                            8'd0: r0 <= sh;
                            8'd1: r1 <= sh;
                            8'd2: r2 <= sh;
                            8'd3: r3 <= sh;
                            default: ;
                        endcase
                    end
                end
                S_RDATA: begin
                    if (n < 4'd8) begin
                        tx <= {tx[6:0], 1'b0};
                        n  <= n + 4'd1;
                    end else begin
                        n   <= 4'd0;
                        ptr <= ptr + 8'd1;
                        if (!sda_q) begin
                            tx <= rd_val(ptr + 8'd1, r0, r1, r2, r3,
                                         reg4_i, reg5_i, reg6_i, reg7_i);
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end
                default: ;
            endcase
        end
    end

    assign sda_o = sda_r;
    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

endmodule
