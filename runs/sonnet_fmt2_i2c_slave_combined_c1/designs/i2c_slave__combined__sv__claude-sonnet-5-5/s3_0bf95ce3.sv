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
        ST_IDLE,
        ST_RX_ADDR,
        ST_RX_PTR,
        ST_RX_DATA,
        ST_TX_DATA
    } state_t;

    state_t state;

    // ---------------- input synchroniser + glitch filter ----------------
    logic scl_s1, scl_s2, scl_f, scl_prev;
    logic sda_s1, sda_s2, sda_f, sda_prev;
    logic [2:0] scl_c, sda_c;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1   <= scl;
            scl_s2   <= scl;
            scl_f    <= scl;
            scl_prev <= scl;
            scl_c    <= 3'd0;
            sda_s1   <= sda_i;
            sda_s2   <= sda_i;
            sda_f    <= sda_i;
            sda_prev <= sda_i;
            sda_c    <= 3'd0;
        end else begin
            scl_s1   <= scl;
            scl_s2   <= scl_s1;
            sda_s1   <= sda_i;
            sda_s2   <= sda_s1;
            scl_prev <= scl_f;
            sda_prev <= sda_f;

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

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_c  = scl_f & sda_prev & ~sda_f;
        stop_c   = scl_f & ~sda_prev & sda_f;
    end

    // ---------------- register file / protocol ----------------
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [3:0] cnt;
    logic       rw;
    logic [7:0] rv;

    always_comb begin
        case (ptr)
            8'd0:    rv = reg0_o;
            8'd1:    rv = reg1_o;
            8'd2:    rv = reg2_o;
            8'd3:    rv = reg3_o;
            8'd4:    rv = reg4_i;
            8'd5:    rv = reg5_i;
            8'd6:    rv = reg6_i;
            8'd7:    rv = reg7_i;
            default: rv = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= ST_IDLE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            rw     <= 1'b0;
            shreg  <= 8'h00;
            txsh   <= 8'h00;
            ptr    <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            if (start_c) begin
                state <= ST_RX_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= ST_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    ST_RX_ADDR, ST_RX_PTR, ST_RX_DATA: begin
                        if (cnt < 4'd8) begin
                            shreg <= {shreg[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                            if (state == ST_RX_PTR) begin
                                ptr <= shreg;
                            end else if (state == ST_RX_DATA) begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0:    reg0_o <= shreg;
                                    8'd1:    reg1_o <= shreg;
                                    8'd2:    reg2_o <= shreg;
                                    8'd3:    reg3_o <= shreg;
                                    default: ;
                                endcase
                            end
                        end
                    end
                    ST_TX_DATA: begin
                        if (cnt < 4'd8) begin
                            cnt <= cnt + 4'd1;
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                            if (sda_f) begin
                                state <= ST_IDLE;
                            end
                        end
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    ST_RX_ADDR, ST_RX_PTR, ST_RX_DATA: begin
                        if (cnt == 4'd8) begin
                            if (state == ST_RX_ADDR) begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= shreg[0];
                                end else begin
                                    state <= ST_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end else begin
                                sda_o <= 1'b0;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                            case (state)
                                ST_RX_ADDR: begin
                                    if (rw) begin
                                        state <= ST_TX_DATA;
                                        txsh  <= rv;
                                        sda_o <= rv[7];
                                        ptr   <= ptr + 8'd1;
                                    end else begin
                                        state <= ST_RX_PTR;
                                    end
                                end
                                ST_RX_PTR:  state <= ST_RX_DATA;
                                default:    state <= ST_RX_DATA;
                            endcase
                        end
                    end
                    ST_TX_DATA: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= txsh[6];
                            txsh  <= {txsh[6:0], 1'b0};
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            txsh  <= rv;
                            sda_o <= rv[7];
                            ptr   <= ptr + 8'd1;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
